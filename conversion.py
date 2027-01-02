"""Offline document interchange. Read bytes only, never follow document links."""
import csv
import html
import io
import math
import re
import zipfile
import pymupdf as pdf

MiB = 1024*1024
MAX_OUTPUT = 480*MiB


class ConversionError(ValueError):
    pass


def require(ok, message):
    if not ok:
        raise ConversionError(message)


def check_package(data):
    with zipfile.ZipFile(io.BytesIO(data)) as doc:
        infos = doc.infolist()
        require(len(infos)<=12000 and sum(x.file_size for x in infos)<=MAX_OUTPUT,
                'This document expands beyond the import limit. Use Print from the source app.')
        for part in infos:
            if part.filename.lower().endswith(('.xml','.rels')):
                require(part.file_size<48*MiB, 'This document contains an oversized XML part.')
                raw = doc.read(part)
                require(b'<!DOCTYPE' not in raw and b'<!ENTITY' not in raw,
                        'External XML definitions are unsupported.')


def text(s):
    return html.escape(str(s or '')).replace('\n','<br/>')


def decode(data):
    if data.startswith((b'\xfe\xff',b'\xff\xfe')):
        return data.decode('utf-16')
    try:
        return data.decode('utf-8-sig')
    except UnicodeDecodeError:
        return data.decode('cp1252',errors='replace')


def add_flow(out, body, archive=None, landscape=False):
    paper = pdf.Rect(0,0,842,595) if landscape else pdf.Rect(0,0,595,842)
    def box(index,filled):
        require(index < 1500,'This document is too long or contains an object larger than the page.')
        return paper,paper+(39,39,-39,-39),None
    style = """
    body{margin:0;font-family:sans-serif;color:#202124;font-size:11pt;line-height:1.32}
    p{margin:0 0 6pt} h1,h2,h3{margin:10pt 0 5pt}
    table{border-collapse:collapse;width:100%;font-size:9pt}
    td,th{border:0.6pt solid #bdc6ce;padding:4pt;vertical-align:top}
    th{background:#e6edf5;text-align:left}
    img{max-width:100%}
    """
    story = pdf.Story(html=body,user_css=style,archive=archive or pdf.Archive())
    with story.write_with_links(box) as pages:
        if len(pages):
            out.insert_pdf(pages)


def table(rows):
    markup = ['<table>']
    for index,row in enumerate(rows):
        cell = 'td' if index else 'th'
        markup.append('<tr>'+''.join('<%s>%s</%s>'%(cell,text(str(value) if value is not None else ''),cell)
                                     for value in row)+'</tr>')
    return ''.join(markup)+'</table>'


def grid(out,title,rows):
    rows = list(rows)
    cols = max((len(row) for row in rows),default=0)
    require(len(rows)*cols<=500000,'Use a smaller sheet or print the workbook from its original app.')
    for c in range(0,cols,9):
        for i in range(0,len(rows),400):
            values = [r[c:c+9] for r in rows[i:i+400]]
            label = '<h2>'+text(title)+'</h2>' if title else ''
            add_flow(out,label+table(values),landscape=True)


def word(out,data):
    from docx import Document
    from docx.table import Table
    doc = Document(io.BytesIO(data))
    markup = []
    archive = pdf.Archive()
    count = 0
    for block in doc.iter_inner_content():
        if isinstance(block,Table):
            markup.append(table([[c.text for c in row.cells] for row in block.rows]))
            continue
        style = block.style.name if block.style else ''
        tag = {'Title':'h1','Heading 1':'h1','Heading 2':'h2','Heading 3':'h3'}.get(style,'p')
        align = {1:'center',2:'right',3:'justify'}.get(block.alignment,'left')
        runs = []
        if 'List Bullet' in style:
            runs.append('• ')
        for run in block.runs:
            if run._r.xpath('.//w:br[@w:type="page"]') and markup:
                add_flow(out,''.join(markup),archive)
                markup = []
            label = text(run.text)
            for attr,element in ((run.bold,'b'),(run.italic,'i'),(run.underline,'u')):
                if attr:
                    label = '<%s>%s</%s>'%(element,label,element)
            css = []
            if run.font.size:
                css.append('font-size:%.2fpt'%run.font.size.pt)
            if run.font.color.rgb is not None:
                css.append('color:#'+str(run.font.color.rgb))
            runs.append('<span style="'+';'.join(css)+'">'+label+'</span>')
            for pic in run._r.xpath('.//a:blip/@r:embed'):
                if pic not in doc.part.related_parts:
                    continue
                img = doc.part.related_parts[pic].blob
                count += 1
                name = 'wordimage%d'%count
                archive.add(img,name)
                extent = run._r.xpath('.//wp:extent')
                w,h = (float(extent[0].get(k))/12700 for k in ['cx','cy']) if extent else (360,240)
                scale = min(1,510/max(1,w),730/max(1,h))
                runs.append('<img width="%d" height="%d" src="%s"/>'%(w*scale,h*scale,name))
        if block.hyperlinks:
            runs = [text(block.text)] + [s for s in runs if s.startswith('<img')]
        body = ''.join(runs)
        if body.strip():
            markup.append('<%s style="text-align:%s">%s</%s>'%(tag,align,body,tag))
    if markup:
        add_flow(out,''.join(markup),archive)


def workbook(out,data):
    import openpyxl
    book = openpyxl.load_workbook(io.BytesIO(data),read_only=True,keep_links=False,data_only=True)
    formulas = openpyxl.load_workbook(io.BytesIO(data),read_only=True,keep_links=False,data_only=False)
    try:
        for sheet in book.worksheets:
            if sheet.sheet_state!='visible':
                continue
            require((sheet.max_column or 1)*(sheet.max_row or 1)<=500000,
                    'The worksheet is too large. Print a selected range from the spreadsheet app.')
            rows = []
            for values,source in zip(sheet.values,formulas[sheet.title].values):
                row = [v if v is not None else alt for v,alt in zip(values,source)]
                while row and row[-1] is None:
                    row.pop()
                rows.append(row)
                require(len(rows)<=100000,'Select a smaller worksheet.')
            grid(out,sheet.title,rows)
    finally:
        book.close()
        formulas.close()


def slides(out,data):
    from pptx import Presentation
    from pptx.enum.shapes import MSO_SHAPE_TYPE
    deck = Presentation(io.BytesIO(data))
    for slide in deck.slides:
        page = out.new_page(width=deck.slide_width/12700,height=deck.slide_height/12700)
        def render(shapes):
            for shape in shapes:
                if shape.shape_type==MSO_SHAPE_TYPE.GROUP:
                    render(shape.shapes)
                    continue
                if any(v is None for v in (shape.left,shape.top,shape.width,shape.height)):
                    continue
                x,y,w,h = (v/12700 for v in (shape.left,shape.top,shape.width,shape.height))
                r = pdf.Rect(x,y,x+w,y+h)
                if r.is_empty:
                    continue
                if shape.shape_type==MSO_SHAPE_TYPE.PICTURE:
                    page.insert_image(r,stream=shape.image.blob,keep_proportion=False)
                elif shape.has_table:
                    page.insert_htmlbox(r,table([[c.text for c in row.cells] for row in shape.table.rows]))
                elif shape.has_text_frame and shape.text.strip():
                    parts = []
                    for para in shape.text_frame.paragraphs:
                        chunks = []
                        for run in para.runs:
                            size = run.font.size.pt if run.font.size else (30 if shape==slide.shapes.title else 18)
                            color = '#222222'
                            if str(run.font.color.type).startswith('RGB'):
                                color = '#'+str(run.font.color.rgb)
                            chunks.append('<span style="font-size:%.3fpt;color:%s;font-weight:%s">%s</span>'%
                                          (size,color,'bold' if run.font.bold else 'normal',text(run.text)))
                        parts.append(''.join(chunks))
                    page.insert_htmlbox(r,'<br/>'.join(parts),css='body{margin:0;font-family:sans-serif}' )
        render(slide.shapes)


def open_document(out,data,ext):
    from defusedxml.ElementTree import fromstring
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        tree = fromstring(z.read('content.xml'))
    def local(node):
        return node.tag.rsplit('}',1)[-1]
    def paragraphs(node):
        return [''.join(e.itertext()) for e in node.iter() if local(e) in ('p','h')]
    if ext=='ods':
        for sheet in tree.iter():
            if local(sheet)!='table':
                continue
            rows = []
            for tr in sheet.iter():
                if local(tr)!='table-row':
                    continue
                row = []
                for c in tr:
                    if local(c) in ('table-cell','covered-table-cell'):
                        repeats = int(next((v for k,v in c.attrib.items() if k.endswith('}number-columns-repeated')),1))
                        row.extend([' '.join(paragraphs(c))]*min(repeats,1024))
                while row and not row[-1]:
                    row.pop()
                if row:
                    rows.append(row)
            grid(out,'',rows)
    else:
        roots = [node for node in tree.iter() if local(node)=='page'] if ext=='odp' else [tree]
        for root in roots:
            add_flow(out,''.join('<p>'+text(line)+'</p>' for line in paragraphs(root)))


def make_pdf(data,ext):
    out = pdf.open()
    if ext in ('docx','xlsx','pptx','odt','ods','odp'):
        check_package(data)
        if ext=='docx':
            word(out,data)
        elif ext=='xlsx':
            workbook(out,data)
        elif ext=='pptx':
            slides(out,data)
        else:
            open_document(out,data,ext)
    elif ext in ('csv','tsv'):
        stream = io.StringIO(decode(data),newline='')
        grid(out,'',csv.reader(stream,delimiter='\t' if ext=='tsv' else ','))
    elif ext in ('txt','md','log','json','xml','yaml','yml','tex','sql','swift','py','css','js'):
        lines = decode(data).splitlines()
        add_flow(out,'<div style="white-space:pre-wrap">'+ '<br/>'.join(text(s) for s in lines)+'</div>')
    elif ext in ('html','htm','xhtml'):
        # No browser, scripts, remote images, cookies or access to local paths.
        source = re.sub(r'(?is)<(script|iframe|object|style)\b[^>]*>.*?</\1\s*>','',decode(data))
        source = re.sub(r'(?is)<(?:base|link|img|embed)\b[^>]*>','',source)
        source = re.sub(r'(?i)\s+(href|src|style)\s*=\s*("[^"]*"|\'[^\']*\'|[^\s>]+)','',source)
        add_flow(out,source)
    elif ext in ('pdf','svg','epub','xps','oxps','cbz','mobi','fb2'):
        if ext in ('epub','xps','oxps','cbz'):
            check_package(data)
        with pdf.open(stream=data,filetype=ext) as source:
            require(not source.needs_pass,'Unlock this document before converting.')
            if source.is_pdf:
                out.insert_pdf(source)
            else:
                with pdf.open(stream=source.convert_to_pdf(),filetype='pdf') as doc:
                    out.insert_pdf(doc)
    else:
        from PIL import Image,ImageOps,ImageSequence
        with Image.open(io.BytesIO(data)) as image:
            for i,frame in enumerate(ImageSequence.Iterator(image)):
                require(i<500 and frame.width*frame.height<=60000000,'Choose a smaller image or fewer frames.')
                pic = ImageOps.exif_transpose(frame)
                scale = min(1,14400/max(pic.width,pic.height))
                page = out.new_page(width=pic.width*scale,height=pic.height*scale)
                stream = io.BytesIO()
                pic.convert('RGBA' if 'A' in pic.getbands() or 'transparency' in pic.info else 'RGB').save(stream,'PNG')
                page.insert_image(page.rect,stream=stream.getvalue())
                if image.format in ('GIF','WEBP'):
                    break
    require(len(out)>0,'No readable pages were found. Try Print from the source application.')
    return out.tobytes(garbage=3,deflate=True)



def clean(value):
    return re.sub('[\x00-\x08\x0b\x0c\x0e-\x1f\x7f\ud800-\udfff]','',value)


def page_text(p,ocr):
    return clean(ocr.get(str(p.number)) or p.get_text('text',sort=True)).strip()


def picture(page,dpi=144,limit=16000000):
    area = page.rect.get_area()
    require(area>0,'Invalid page dimensions.')
    ratio = min(dpi/72,math.sqrt(limit/area),24000/max(page.rect.width,page.rect.height))
    pix = page.get_pixmap(matrix=pdf.Matrix(ratio,ratio),alpha=False,annots=True)
    pix.set_dpi(max(1,round(72*ratio)),max(1,round(72*ratio)))
    return pix


def ruled_tables(page):
    if page.rect.get_area()<1500000 and len(page.read_contents())<1500000 and page.rotation==0:
        try:
            finder = page.find_tables()
            return [(pdf.Rect(t.bbox), t.extract()) for t in finder.tables if t.row_count>1 and t.col_count>1]
        except (RuntimeError,ValueError,IndexError,TypeError):
            pass
    return []


def word_file(doc,indices,ocr,visual):
    from docx import Document
    from docx.shared import Pt,RGBColor
    from docx.enum.section import WD_SECTION_START
    result = Document()
    result.core_properties.author = ''
    result.core_properties.comments = ''
    for j,i in enumerate(indices):
        page = doc[i]
        section = result.add_section(WD_SECTION_START.NEW_PAGE) if j else result.sections[0]
        w,h = page.rect.width,page.rect.height
        scale = min(1,1500/max(w,h))
        w,h = max(144,w*scale),max(144,h*scale)
        section.page_width,section.page_height = Pt(w),Pt(h)
        margin = 2 if visual else min(36,min(w,h)*.085)
        section.left_margin = section.right_margin = section.top_margin = section.bottom_margin = Pt(margin)
        inner = w-2*margin
        if visual or not page_text(page,ocr):
            stream = io.BytesIO(picture(page).tobytes('png'))
            paragraph = result.add_paragraph()
            paragraph.paragraph_format.space_after = Pt(0)
            paragraph.add_run().add_picture(stream,width=Pt(inner-1),height=Pt(h-2*margin-12))
            continue
        if str(i) in ocr:
            result.add_paragraph(clean(ocr[str(i)]))
            continue
        flags = pdf.TEXTFLAGS_DICT
        if page.rect.get_area()>2000000:
            flags &= ~pdf.TEXT_PRESERVE_IMAGES
        tables = ruled_tables(page)
        emitted = set()
        for block in page.get_text('dict',flags=flags,sort=True)['blocks']:
            if block['type']==1:
                r = pdf.Rect(block['bbox'])
                if r.get_area() < 144 or r.get_area()>.8*page.rect.get_area():
                    continue
                try:
                    raw = io.BytesIO(block['image'])
                    result.add_picture(raw,width=Pt(min(inner,r.width*scale)))
                except (ValueError,KeyError,TypeError,ZeroDivisionError):
                    continue
            elif block.get('lines'):
                para = None
                for line in block['lines']:
                    rect = pdf.Rect(line['bbox'])
                    t = next((k for k,(area,_) in enumerate(tables) if (rect.tl+rect.br)*.5 in area),None)
                    if t is not None:
                        if t not in emitted:
                            emitted.add(t)
                            values = tables[t][1]
                            grid = result.add_table(rows=len(values),cols=max(len(row) for row in values))
                            grid.style = 'Table Grid'
                            for r,row in enumerate(values):
                                cells = grid.rows[r].cells
                                for c,cell in enumerate(row):
                                    cells[c].text = clean(cell or '')
                                    if r==0:
                                        for run in cells[c].paragraphs[0].runs:
                                            run.bold = True
                        para = None
                        continue
                    if para is None:
                        para = result.add_paragraph()
                        para.paragraph_format.space_after = Pt(4)
                    else:
                        para.add_run().add_break()
                    for s in line['spans']:
                        run = para.add_run(clean(s['text']))
                        run.bold = bool(s['flags'] & 16)
                        run.italic = bool(s['flags'] & 2)
                        run.font.name = s['font'].split('+')[-1]
                        run.font.size = Pt(max(4,min(180,s['size']*scale)))
                        run.font.color.rgb = RGBColor.from_string('%06X'%s['color'])
    stream = io.BytesIO()
    result.save(stream)
    return stream.getvalue()


def powerpoint(doc,indices,ocr,visual):
    from pptx import Presentation
    from pptx.util import Pt
    from pptx.dml.color import RGBColor
    from pptx.enum.text import MSO_ANCHOR,MSO_AUTO_SIZE
    deck = Presentation()
    first = doc[indices[0]].rect
    sw,sh = max(72,960*first.width/max(first.width,first.height)),max(72,960*first.height/max(first.width,first.height))
    deck.slide_width,deck.slide_height = Pt(sw),Pt(sh)
    for i in indices:
        page = doc[i]
        slide = deck.slides.add_slide(deck.slide_layouts[6])
        scale = min(sw/page.rect.width,sh/page.rect.height)
        w,h = page.rect.width*scale,page.rect.height*scale
        left,top = (sw-w)/2,(sh-h)/2
        lines = []
        if not visual and str(i) not in ocr:
            blocks = page.get_text('dict',flags=pdf.TEXTFLAGS_DICT & ~pdf.TEXT_PRESERVE_IMAGES)['blocks']
            lines = [l for b in blocks for l in b.get('lines',[]) if l['spans']]
        if lines:
            # Remove selectable text from a private one-page copy before
            # placing editable PowerPoint boxes above the remaining artwork.
            temp = pdf.open()
            temp.insert_pdf(doc,from_page=i,to_page=i)
            art = temp[0]
            require(not any(a.type[0]==12 for a in art.annots()),'Apply or remove pending redactions before exporting editable slides.')
            art.add_redact_annot(art.rect*art.derotation_matrix,fill=False)
            require(art.apply_redactions(images=0,graphics=0,text=0),'Choose the layout-only slides option for this page.')
            image = picture(art)
        else:
            image = picture(page)
        slide.shapes.add_picture(io.BytesIO(image.tobytes('png')),Pt(left),Pt(top),Pt(w),Pt(h))
        if not visual and str(i) in ocr:
            slide.notes_slide.notes_text_frame.text = clean(ocr[str(i)])
        for line in lines:
            bounds = pdf.Rect(line['bbox'])*page.rotation_matrix
            dx,dy = line['dir']
            degrees = (math.degrees(math.atan2(dy,dx))+page.rotation)%360
            mid = (bounds.tl+bounds.br)*.5
            height = max(1,max(s['size'] for s in line['spans'])*scale*1.22)
            width = max(1,math.hypot(bounds.width,bounds.height)*scale)
            shape = slide.shapes.add_textbox(Pt(left+mid.x*scale-width/2),Pt(top+mid.y*scale-height/2),Pt(width),Pt(height))
            shape.rotation = degrees
            frame = shape.text_frame
            frame.word_wrap = False
            frame.auto_size = MSO_AUTO_SIZE.NONE
            frame.vertical_anchor = MSO_ANCHOR.MIDDLE
            frame.margin_left = frame.margin_top = frame.margin_right = frame.margin_bottom = 0
            for span in line['spans']:
                run = frame.paragraphs[0].add_run()
                run.text = clean(span['text'])
                run.font.name = span['font'].split('+')[-1]
                run.font.size = Pt(max(1,min(400,span['size']*scale)))
                run.font.bold = bool(span['flags']&16)
                run.font.italic = bool(span['flags']&2)
                run.font.color.rgb = RGBColor.from_string('%06X'%span['color'])
    stream = io.BytesIO()
    deck.save(stream)
    return stream.getvalue()


def rows(page,ocr):
    # Use actual cell borders when present. Fall back to aligned words with
    # generous gaps so a sentence isn't split at every space.
    if str(page.number) in ocr:
        return [[s] for s in clean(ocr[str(page.number)]).splitlines()]
    tables = ruled_tables(page)
    if tables:
        found = []
        for _,values in tables:
            if found:
                found.append([])
            found.extend(values)
        return found
    words = []
    for *coords,word,_,_,_ in page.get_text('words'):
        r = pdf.Rect(coords)*page.rotation_matrix
        words.append(((r.y0+r.y1)/2,r.x0,r.x1,r.height,word))
    grouped = []
    for y,x,right,height,word in sorted(words):
        if not grouped or y-grouped[-1][0]>max(2,.4*height):
            grouped.append((y,[]))
        grouped[-1][1].append((x,right,height,word))
    grid = []
    for _,line in grouped:
        row = []
        last = None
        for x,right,height,word in sorted(line):
            if last is None or x-last>max(7,.85*height):
                row.append(word)
            else:
                row[-1] += ' '+word
            last = right
        grid.append(row)
    return grid


def sheets(doc,indices,ocr,as_csv):
    stream = io.BytesIO()
    if as_csv:
        content = io.StringIO(newline='')
        writer = csv.writer(content)
    else:
        import xlsxwriter
        book = xlsxwriter.Workbook(stream,{'in_memory':True,'strings_to_formulas':False,'strings_to_urls':False})
        first = book.add_format({'bold':True,'bg_color':'#E8EFF9','font_color':'#153462','text_wrap':True})
        body = book.add_format({'text_wrap':True,'valign':'top'})
    populated = False
    for j,i in enumerate(indices):
        grid = rows(doc[i],ocr)
        if not as_csv:
            sheet = book.add_worksheet('Page %d'%(i+1))
            widths = {}
            sheet.freeze_panes(1,0)
        elif j:
            writer.writerow([])
        for r,row in enumerate(grid):
            require(r<1048576 and len(row)<=16384,'This table exceeds Excel limits.')
            values = [clean(str(v)) if v is not None else '' for v in row]
            populated |= any(values)
            if as_csv:
                writer.writerow(["'"+v if re.match(r'^[\s]*[=+@-]',v) and not re.fullmatch(r'-?\d+(?:\.\d+)?',v) else v for v in values])
            else:
                for c,value in enumerate(values):
                    require(len(value)<=32767,'A cell exceeds Excel’s text limit. Export as CSV instead.')
                    style = first if r==0 else body
                    if r and re.fullmatch(r'-?(?:0|[1-9]\d{0,13})(?:\.\d+)?',value) and len(value)<16:
                        sheet.write_number(r,c,float(value),style)
                    else:
                        sheet.write_string(r,c,value,style)
                    widths[c] = max(widths.get(c,10),min(62,len(value)+3))
        if not as_csv:
            for c,width in widths.items():
                sheet.set_column(c,c,width)
    require(populated,'No text or cells found. Enable recognition for scanned pages.')
    if as_csv:
        return content.getvalue().encode('utf-8-sig')
    book.close()
    return stream.getvalue()


def export_pdf(data,q):
    doc = pdf.open(stream=data,filetype='pdf')
    kind = q['format']
    ocr = q.get('ocr',{})
    indices = q.get('pages',list(range(len(doc))))
    require(indices and all(isinstance(i,int) and 0<=i<len(doc) for i in indices),'Invalid page range.')
    if kind in ('docx','docx-layout'):
        return word_file(doc,indices,ocr,kind.endswith('-layout'))
    if kind in ('pptx','pptx-layout'):
        return powerpoint(doc,indices,ocr,kind.endswith('-layout'))
    if kind in ('xlsx','csv'):
        return sheets(doc,indices,ocr,kind=='csv')
    if kind in ('txt','rtf','xml','html'):
        blocks = [page_text(doc[i],ocr) for i in indices]
        if kind=='html':
            import base64
            result = ['<!doctype html><html><head><meta charset="utf-8"><title>PDF pages</title>'
                      '<style>body{background:#eee;margin:0}section{max-width:1100px;background:white;margin:20px auto;break-after:page}'
                      'img{width:100%}summary,pre{padding:1rem}pre{white-space:pre-wrap}@media print{details{display:none}}</style></head><body>']
            for i,label in zip(indices,blocks):
                image = base64.b64encode(picture(doc[i],108).tobytes('png')).decode('ascii')
                result.append('<section><img alt="Page %d" src="data:image/png;base64,%s"><details><summary>Page %d text</summary><pre>%s</pre></details></section>'%
                              (i+1,image,i+1,html.escape(label)))
            return (''.join(result)+'</body></html>').encode()
        require(any(blocks),'No text found. Enable recognition for scanned pages or export as images.')
        if kind=='xml':
            return ('<?xml version="1.0" encoding="UTF-8"?><document>'+''.join(
                '<page number="%d">%s</page>'%(i+1,html.escape(s)) for i,s in zip(indices,blocks))+'</document>').encode()
        if kind=='rtf':
            def escape(s):
                import struct
                return ''.join(r'\par ' if c==10 else chr(c) if 32<=c<127 and c not in (92,123,125)
                               else r'\u%d?'%c for c, in struct.iter_unpack('<h',s.encode('utf-16-le')))
            return (r'{\rtf1\ansi\uc1\fs22 '+r'\page '.join(escape(label) for label in blocks)+'}').encode('ascii')
        return '\n\n\f\n\n'.join(blocks).encode()
    require(kind in ('png','jpg','tiff','bmp','svg','webp'),'Unsupported output format.')
    def render(page):
        if kind=='svg':
            return page.get_svg_image(text_as_path=True).encode()
        pix = picture(page,q.get('dpi',144),40000000)
        if kind in ('png','jpg'):
            return pix.tobytes('jpeg' if kind=='jpg' else 'png',jpg_quality=94)
        from PIL import Image
        stream = io.BytesIO()
        Image.frombytes('RGB',(pix.width,pix.height),pix.samples).save(stream,kind.upper(),dpi=(pix.xres,pix.yres))
        return stream.getvalue()
    if len(indices)==1:
        return render(doc[indices[0]])
    output = io.BytesIO()
    with zipfile.ZipFile(output,'w',zipfile.ZIP_DEFLATED,compresslevel=2) as package:
        for i in indices:
            package.writestr('Page-%04d.%s'%(i+1,kind),render(doc[i]))
            require(output.tell()<=MAX_OUTPUT,'Choose fewer pages or lower resolution.')
    return output.getvalue()


def convert(data,q):
    if q['mode']=='Create PDF' and q['format']=='pdfs':
        doc = pdf.open()
        offset = 0
        for length in q['lengths']:
            with pdf.open(stream=data[offset:offset+length],filetype='pdf') as partial:
                require(not partial.needs_pass,'Unlock this file before converting.')
                doc.insert_pdf(partial)
            offset += length
        require(len(doc) and offset==len(data),'No complete documents to merge.')
        result = doc.tobytes(garbage=3,deflate=True)
    elif q['mode']=='Create PDF':
        result = make_pdf(data,q['format'])
    else:
        result = export_pdf(data,q)
    require(result and len(result)<=MAX_OUTPUT,'Choose fewer pages or lower resolution.')
    return result

