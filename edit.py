import sys,json,os,math
sys.path.insert(0,os.path.dirname(__file__))
import pymupdf as m
import drawing, lettering
m.TOOLS.set_small_glyph_heights(True)
class EditError(ValueError):
    def __init__(self, message, reason):
        super().__init__(message)
        self.reason = reason

def check(ok, msg, reason='invalidData'):
    if not ok: raise EditError(msg, reason)
def psname(data):
    import struct
    def ushort(offset): return struct.unpack_from('>H',data,offset)[0]
    try:
        for i in range(12,12+16*ushort(4),16):
            if data[i:i+4]!=b'name': continue
            start=struct.unpack_from('>I',data,i+8)[0]
            for j in range(start+6,start+6+12*ushort(start+2),12):
                if ushort(j+6)==6:
                    k=start+ushort(start+4)+ushort(j+10)
                    return data[k:k+ushort(j+8)].decode('utf-16-be' if ushort(j) in (0,3) else 'macroman')
    except (struct.error,UnicodeError): pass
def font_face(path, name):
    """Resolve a user-selected face, including fonts in a macOS collection."""
    from fontTools.ttLib import TTFont
    import struct, io
    with open(path, 'rb') as stream:
        header = stream.read(12)
    count = struct.unpack('>I', header[8:])[0] if header.startswith(b'ttcf') else 1
    for face in range(min(count,256)):
        with TTFont(path,fontNumber=face,lazy=True,recalcTimestamp=False) as f:
            if f['name'].getDebugName(6) != name: continue
            if 'OS/2' in f:
                check(not (f['OS/2'].fsType & 0x202), 'This face restricts embedding. Choose a different font.', 'unsupportedFont')
            out = io.BytesIO()
            f.save(out)
            return out.getvalue()
    return None

def mapped_subset(d, xref, buf, name):
    """Expose the PDF's own single-byte symbol glyphs to CoreText and MuPDF.

    Some CAD exporters assign private-use codes in the TrueType font and put
    the readable characters only in the PDF ToUnicode CMap. Retain glyph IDs.
    """
    from io import BytesIO
    from fontTools.ttLib import TTFont
    from fontTools.ttLib.tables._c_m_a_p import CmapSubtable
    kind, ref = d.xref_get_key(xref, 'ToUnicode')
    if kind != 'xref' or not buf.startswith(b'\x00\x01\x00\x00'): return buf
    try:
        with TTFont(BytesIO(buf),recalcTimestamp=False) as f:
            if f.getBestCmap() or 'cmap' not in f: return buf
            table = f['cmap'].getcmap(3,0)
            if not table: return buf
            if 'OS/2' in f and f['OS/2'].fsType & 0x202: return None
            pdf = m._as_pdf_document(d)
            cm = m.mupdf.pdf_load_embedded_cmap(pdf,m.mupdf.pdf_new_indirect(pdf,int(ref.split()[0]),0))
            mapping = {}
            for code,glyph in table.cmap.items():
                if not 0xF000 <= code <= 0xF0FF: continue
                u = m.mupdf.pdf_lookup_cmap(cm,code-0xF000)
                if 0x20 <= u < 0xFFFF and not 0xD800 <= u <= 0xDFFF:
                    mapping[u] = glyph
            if not mapping: return buf
            f['cmap'].tables = []
            for platform,encoding in ((0,3),(3,1)):
                tab = CmapSubtable.newSubtable(4)
                tab.platformID,tab.platEncID,tab.language = platform,encoding,0
                tab.cmap = mapping
                f['cmap'].tables.append(tab)
            for key,val in ((1,name),(2,'Regular'),(4,name),(6,name.replace(' ',''))):
                f['name'].setName(val,key,3,1,0x409)
            output = BytesIO()
            f.save(output)
            return output.getvalue()
    except Exception:
        return buf  # Unrecognized maps still go through normal glyph checks.

def to_unicode(d,xref,font,text):
    # A font may use one glyph for several Unicode characters (including
    # hyphen and soft hyphen). Keep the code points actually typed on copy.
    if d.xref_get_key(xref,'Encoding')[1]!='/Identity-H': return
    codes={}
    for char in text:
        glyph=font.has_glyph(ord(char))
        if not glyph: continue
        if glyph in codes and codes[glyph]!=char: return
        codes[glyph]=char
    if not codes: return
    lines=['/CIDInit /ProcSet findresource begin','12 dict begin','begincmap',
           '/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def',
           '/CMapName /Folio-UCS def','/CMapType 2 def','1 begincodespacerange',
           '<0000> <FFFF>','endcodespacerange']
    entries=sorted(codes.items())
    for i in range(0,len(entries),100):
        chunk=entries[i:i+100]
        lines.append('%d beginbfchar' % len(chunk))
        lines.extend('<%04X> <%s>' % (gid,c.encode('utf-16-be').hex()) for gid,c in chunk)
        lines.append('endbfchar')
    lines.extend(['endcmap','CMapName currentdict /CMap defineresource pop','end','end',''])
    ref=d.get_new_xref()
    d.update_object(ref,'<<>>')
    d.update_stream(ref,'\n'.join(lines).encode('ascii'))
    d.xref_set_key(xref,'ToUnicode',str(ref)+' 0 R')

def original_font(d,p,name):
    refs = {a[0]:a for a in p.get_fonts(full=True) if a[1] in ('ttf','otf','cff')}
    hits = [x for x,a in refs.items() if a[3].split('+')[-1] == name]
    if not hits:
        hits = [x for x in refs if psname(d.extract_font(x)[3])==name]
    if not hits: return None
    buf = d.extract_font(hits[0])[3]
    if not buf or any(d.extract_font(x)[3] != buf for x in hits[1:]): return None
    return mapped_subset(d,hits[0],buf,name)

def text_blocks(p):
    flags=m.TEXTFLAGS_DICT & ~m.TEXT_PRESERVE_IMAGES
    if max(p.rect.width,p.rect.height)>=1200:
        flags |= m.TEXT_INHIBIT_SPACES
    return p.get_text('dict',flags=flags)['blocks']

def text_angle(line):
    dx,dy = line['dir']
    angle = math.degrees(math.atan2(-dy,dx))
    return round(angle) if abs(angle-round(angle)) < .001 else angle

def indexed_spans(blocks):
    # Some drawings paint the same label twice at sub-pixel offsets. Treat
    # only visually identical copies as a single hit. Keep other overlaps.
    seen = {}
    for b in blocks:
        for i,line in enumerate(b.get('lines',[])):
            for s in line['spans']:
                key = (s['text'],s['color'],s['font'],tuple(line['dir']),round(s['size'],3))
                box = s['bbox']
                matches = seen.setdefault(key,[])
                if any(max(abs(a-b) for a,b in zip(box,r))<.01 for r in matches[-32:]): continue
                matches.append(box)
                yield b,i,s

def line_box(line,s):
    angle=text_angle(line)
    mat=m.Matrix(angle)
    r=(m.recover_quad(tuple(line['dir']),s)*mat).rect
    # For upside-down runs some exporters report the text box below the
    # baseline. Anchor the em box to the actual origin and writing direction.
    if abs(angle)==180 and s['ascender']>s['descender']:
        pt=m.Point(s['origin'])*mat
        top=pt.y-s['size']*s['ascender']/(s['ascender']-s['descender'])
        return m.Rect(pt.x,top,pt.x+r.width,top+s['size'])
    return r

def glyphs(p):
    return [(chr(c[0]),c[2]) for run in p.get_texttrace() for c in run['chars']
            if not chr(c[0]).isspace()]

def verify_removal(before,after,group,mat,boxes):
    """A dense drawing must lose only the selected glyphs, at their origins."""
    pos=0
    removed=[]
    message='The PDF could not isolate this label from surrounding text. No changes were applied.'
    for c,(x,y) in before:
        if pos<len(after):
            other,(u,v)=after[pos]
            if c==other and max(abs(x-u),abs(y-v))<.05:
                pos+=1
                continue
        origin=m.Point(x,y)*mat
        check(any(box.x0-.1 <= origin.x <= box.x1+.1 and
                  abs(origin.y-(m.Point(s['origin'])*mat).y)<max(.1,s['size']*.12)
                  for s,box in zip(group,boxes)),message,'overlap')
        removed.append(c)
    expected=''.join(''.join(s['text'].split()) for s in group)
    actual=''.join(removed)
    check(pos==len(after) and expected and actual and actual==expected*(len(actual)//len(expected)),
          message,'overlap')

def select_span(spans,point,tolerance):
    # Test against each oriented label, not the large axis-aligned bounding
    # rectangle that surrounds a diagonal run of text.
    hits = []
    for b,i,s in spans:
        if not s['text'].strip(): continue
        pad=tolerance+s['size']
        if point not in (m.Rect(s['bbox']) + (-pad,-pad,pad,pad)): continue
        line = b['lines'][i]
        mat = m.Matrix(text_angle(line))
        box = line_box(line,s)
        pt = point * mat
        dist = pt.distance_to(box)
        if dist <= min(tolerance,s['size']*.55):
            hits.append((dist,b,i,s))
    if not hits: return None
    hits.sort(key=lambda h:h[0])
    check(len(hits)==1 or hits[1][0]-hits[0][0]>.01,
          'Zoom in and click one label. Several text runs overlap here.', 'noTextHit')
    return hits[0][1:]

def band_rects(rect, angle):
    # Short segments follow diagonal lettering without erasing nearby labels.
    back = m.Matrix(-angle)
    n = 1 if angle % 90 == 0 else min(512,max(1,math.ceil(rect.width / rect.height * 2)))
    pad = min(.05,rect.width/4)
    step = (rect.width - 2*pad)/n
    for j in range(n):
        start = rect.x0+pad+j*step
        yield m.Rect(start,rect.y0+rect.height*.39,start+step,rect.y1-rect.height*.39) * back

def edit(d,q):
    p=d[q['page']]
    mode=q['mode']
    if mode=='Index Text': return dict(blocks=text_blocks(p))
    point=m.Point(q['x'],q['y'])
    box=p.rect*p.derotation_matrix
    check(not any(a.type[0]==12 for a in p.annots()),'This page has pending redactions.', 'redactions')
    outline=None
    if mode in ('Linework','Outlined Text'):
        try:
            selection=drawing.vector_selection(p,q)
            if not q.get('apply') and 'text' not in q:
                return selection[2]
            check(q.get('selection')==selection[2]['selection'],'Select these paths again.','overlap')
            if mode=='Linework':
                drawing.change_vectors(p,q,selection)
                return d.tobytes(garbage=3,deflate=True)
            check(q.get('text','').strip(),'Type replacement text or cancel to keep the original paths.','noTextHit')
            outline=selection[2]
            drawing.change_vectors(p,q,selection)
            mode='Add Text'
        except drawing.Unsupported as error:
            raise EditError(str(error),'invalidData')
        except (ValueError,IndexError,OverflowError,RuntimeError,drawing.zlib.error):
            raise EditError('Folio could not isolate these paths safely.','invalidData')
    show=None
    if mode in ('Edit Text','Add Text'):
        # Points and redactions are always in unrotated crop coordinates.
        # Inline frames, measurements and reflow use the text baseline axes.
        blocks=json.loads(q['index'])['blocks'] if q.get('index') else q.get('blocks')
        if blocks is None: blocks=text_blocks(p)
        allspans=list(indexed_spans(blocks))
        sheet=max(box.width,box.height)>=1200 or len(allspans)>350
        if mode=='Add Text':
            group=[]
            angle=q.get('angle',p.rotation)
            mat=m.Matrix(angle)
            start=m.Point(outline['rect'][:2]) if outline else point*mat
            r=m.Rect(start.x,start.y,start.x+q['width'],start.y+q['size'])
            name='Helvetica'
            buf=None
            s=dict(size=q['size'],origin=(start.x,start.y+(.72 if outline else .8)*q['size']),color=0)
            old=''
        else:
            hit=select_span(allspans,point,max(0,min(6,q.get('tolerance',0))))
            if not hit and q.get('allowEmpty') and 'text' not in q: return dict(empty=True)
            check(hit,'Click on a text run.', 'noTextHit')
            b,i,s=hit
            lines=b['lines']
            angle=text_angle(lines[i])
            mat=m.Matrix(angle)
            group=[s]
            # Drawing cells are independent even when their baselines happen
            # to have the same spacing as rows of a paragraph.
            if not sheet and angle==0:
                for step in (-1,1):
                    j=i+step
                    while len(lines[i]['spans'])==1 and 0<=j<len(lines):
                        l=lines[j]
                        if len(l['spans'])!=1 or text_angle(l)!=0: break
                        t=l['spans'][0]
                        prev=lines[j-step]['spans'][0]
                        gap=(t['origin'][1]-prev['origin'][1])*step
                        if any(t[k]!=s[k] for k in ('font','size','color','flags')) or abs(t['origin'][0]-s['origin'][0])>2 or not .9*s['size']<gap<1.65*s['size']: break
                        group.insert(0,t) if step<0 else group.append(t)
                        j+=step
            s=group[0]
            boxes=[line_box(lines[i],t) for t in group]
            r=m.Rect(boxes[0])
            for other in boxes[1:]: r.include_rect(other)
            old=' '.join(t['text'].strip() for t in group)
            name=s['font'].split('+')[-1]
            if len(group)==1:
                try: show=lettering.original_show(p,s,angle)
                except (ValueError,IndexError,OverflowError,RuntimeError,drawing.zlib.error):
                    show=None
            if show and not (sheet or angle or abs(show.scale-1)>.001 or 'Narrow' in name or 'Condensed' in name):
                show=None
            if show:
                # MuPDF's extracted size is the geometric mean of the two
                # axes. The vertical em comes from the actual PDF text matrix.
                baseline=(m.Point(s['origin'])*mat).y
                r.y0=baseline-(baseline-r.y0)*show.em/s['size']
                r.y1=r.y0+show.em
            buf=original_font(d,p,name) if 'text' not in q else None
            if 'text' not in q:
                import base64
                center=(boxes[0].tl+boxes[0].br)*.5*m.Matrix(-angle) if q.get('tolerance') else point
                return dict(text=old,leading=(group[1]["origin"][1]-s["origin"][1])/s["size"] if len(group)>1 else 1.22,
                            size=show.em if show else s['size'],rect=list(r),width=r.width,font=name,color=s['color'],sheet=sheet,
                            **(dict(show.metadata(),baseline=baseline-r.y0) if show else {}),
                            angle=angle,hit=list(center),embedded=base64.b64encode(buf).decode() if buf else '')
        others=[]
        for block,idx,t in allspans:
            if any(t is g for g in group): continue
            line=block['lines'][idx]
            direction=text_angle(line)
            if direction==0:
                others.append((m.Rect(t['bbox']),None,None))
            else:
                local=line_box(line,t)
                others.append((local*m.Matrix(-direction),local,m.Matrix(direction)))
        def collides(bounds):
            return any(bounds.intersects(raw) and (local is None or local.intersects(bounds*transform))
                       for raw,local,transform in others)
        text=q['text']
        size=q['size']
        check(1<=size<=300,'Choose a size between 1 and 300 pt.', 'invalidSize')
        x,y=q.get('anchor',[r.x0,r.y0])
        width=q.get('width',(box*mat).x1-x)
        if show and not q.get('face') and not q.get('alignment') and abs(size-show.em)<.0001 and (
                abs(x-r.x0)+abs(y-r.y0)<.001 and q.get('color',s['color'])==s['color'] and '\n' not in text):
            replacement=show.replacement(text)
            if replacement:
                changes,advance=replacement
                if advance>r.width+.02:
                    extension=m.Rect(r.x1,r.y0,r.x0+advance,r.y1)*m.Matrix(-angle)
                    check(box.contains(extension) and not collides(extension),
                          'The new label would touch other text or leave the page.', 'overlap')
                if abs(width-r.width)<.01 or advance<=width+.02:
                    drawing.patch(p,show.data,changes)
                    return d.tobytes(garbage=3,deflate=True)
            elif not q.get('fallback'):
                check(False,'These characters or this length cannot use the original glyphs and positions. Choose a font or allow substitution.', 'unsupportedFont')
        if group and not q.get('face'):
            buf=original_font(d,p,name)
        if q.get('face'):
            name=q['face']
            buf=font_face(q['fontPath'],name)
            check(buf is not None,'The selected font is unavailable. Choose a different font.', 'unsupportedFont')
        font=None
        if buf:
            try: font=m.Font(fontbuffer=buf)
            except Exception: pass
        elif name in m.Base14_fontnames: font=m.Font(fontname=name)
        if not q.get('face') and q.get('local') and (not font or any(not font.has_glyph(ord(c)) for c in text if not c.isspace())):
            local=font_face(q['local'],q.get('localName',name))
            if local:
                buf=local
                font=m.Font(fontbuffer=buf)
        if text and (not font or any(not font.has_glyph(ord(c)) for c in text if not c.isspace()) or (not buf and any(ord(c)>255 for c in text))):
            check(q.get('fallback'),'Font unavailable or missing glyphs. Enable Helvetica substitution to continue.', 'unsupportedFont')
            check(all(ord(c)<=255 for c in text),'Helvetica substitution supports Latin-1 only.', 'unsupportedFont')
            name='Helvetica'
            buf=None
            font=m.Font(fontname=name)
        leading=(group[1]['origin'][1]-s['origin'][1])/s['size'] if len(group)>1 else 1.22
        leading=q.get('leading',leading)
        check(.9<=leading<=4 and width>0,'Invalid line spacing or frame width.','invalidSize')
        align=q.get('alignment',0)
        color=m.sRGB_to_pdf(int(q.get('color',s['color'])))
        origin=m.Point(s['origin'])*mat if group else m.Point(s['origin'])
        baseline=y+(origin.y-r.y0)*size/(show.em if show else s['size'])
        squeeze=1
        if show and not q.get('face'):
            squeeze=show.scale
        elif group and sheet and text and not q.get('face') and old:
            # Preserve the horizontal scaling of condensed CAD lettering.
            measured=font.text_length(old,fontsize=s['size'])
            if measured>0: squeeze=max(.4,min(1.7,r.width/measured))
            advance=font.text_length(text,fontsize=size)*squeeze
            if '\n' not in text and width < advance <= width*1.25 and abs(size-s['size'])<.01:
                squeeze*=width/advance
        def measure(value): return font.text_length(value,fontsize=size)*squeeze
        rows=[]
        endings=set()
        for para in text.splitlines():
            row=''
            for word in para.split():
                test=(row+' '+word).strip()
                if row and measure(test)>width+.25:
                    rows.append(row)
                    row=word
                else: row=test
                check(measure(row)<=width+.25,'A word exceeds the frame. Increase width or reduce type size.', 'editOutsidePage')
            rows.append(row)
            endings.add(len(rows)-1)
        offsets=[]
        for j,row in enumerate(rows):
            advance=measure(row)
            gap=width-advance
            left=x+({1:gap/2,2:gap}.get(align,0))
            spread=gap/row.count(' ') if align==3 and j not in endings and ' ' in row else 0
            offsets.append((left,spread))
        for j,row in enumerate(rows):
            if not row: continue
            top=y+j*leading*size
            left,spread=offsets[j]
            target=m.Rect(left,top,x+width if spread else left+measure(row),top+size)
            bounds=target*m.Matrix(-angle)
            # Existing CAD labels often have nearly touching font boxes.
            # Allow their original footprint. Reject collisions on expansion.
            in_place=group and sheet and (r+(-.02,-.02,.02,.02)).contains(target)
            check(box.contains(bounds) and (in_place or not collides(bounds)),
                  'Reflow would overlap other text or leave the page.', 'overlap')
        if group:
            before=glyphs(p) if sheet or angle else None
            for a in boxes:
                for inner in band_rects(a,angle):
                    check(not inner.is_empty and not collides(inner),'Text overlaps another run.', 'overlap')
                    p.add_redact_annot(inner,fill=False)
            check(p.apply_redactions(images=0,graphics=0,text=0),'Could not remove the original text.')
            if before is not None: verify_removal(before,glyphs(p),group,mat,boxes)
        if buf and rows:
            import uuid
            name='Folio'+uuid.uuid4().hex
            first_new=d.xref_length()
            ref=p.insert_font(fontname=name,fontbuffer=buf)
            if ref>=first_new: to_unicode(d,ref,font,' '.join(rows))
        for j,row in enumerate(rows):
            if not row: continue
            left,spread=offsets[j]
            for piece in (row.split() if spread else [row]):
                pos=m.Point(left,baseline+j*leading*size)*m.Matrix(-angle)
                morph=(pos,m.Matrix(squeeze,1)*m.Matrix(angle))
                p.insert_text(pos,piece,fontname=name,fontsize=size,color=color,morph=morph)
                left+=measure(piece+' ')+spread
    else:
        if mode=='Edit Image':
            images=p.get_image_info(xrefs=True)
            rects=[m.Rect(x['bbox']) for x in images]
            hits=[r for r in rects if point in r]
            if not hits and q.get("allowEmpty") and "text" not in q and "path" not in q: return dict(empty=True)
            check(len(hits)==1,'Click a single embedded bitmap image.', 'noImageHit')
            r=hits[0]
            if 'path' not in q: return dict(width=r.width,height=r.height,rect=list(r))
            if 'target' in q:
                im=images[rects.index(r)]
                a,b,c,e,_,_=im['transform']
                target=m.Rect(q['target'])
                check(im['xref'] and a>0 and e>0 and b==c==0,'Only upright embedded images can be resized.', 'unsupportedOrientation')
                check(box.contains(target) and not any(t!=r and t.intersects(target) for t in rects),'Resize inside the page without covering another image.', 'overlap')
            check(not any(t is not r and t.intersects(r) for t in rects),'Overlapping images cannot be edited separately.', 'overlap')
            p.add_redact_annot(r,fill=False)
            p.apply_redactions(images=1,graphics=0,text=1)
            p=d.reload_page(p)
            check(not any(point in m.Rect(t['bbox']) for t in p.get_image_info()),'Cannot remove this image independently.')
            if 'target' in q: p.insert_image(target,xref=im['xref'],keep_proportion=False)
            point=r.tl
        if q['path']:
            pix=m.Pixmap(q['path'])
            w=q['width']
            if mode=='Add Image':
                w=min(w,box.width,box.height*pix.width/pix.height)
            else:
                w=min(w,box.x1-point.x,(box.y1-point.y)*pix.width/pix.height)
            h=w*pix.height/pix.width
            if mode=='Add Image':
                point=m.Point(min(point.x,box.x1-w),min(point.y,box.y1-h))
            target=m.Rect(point.x,point.y,point.x+w,point.y+h)
            check(w>=1 and box.contains(target),'Reduce image width to fit the page.', 'editOutsidePage')
            p.insert_image(target,stream=pix.tobytes('png'))
    return d.tobytes(garbage=4,deflate=True)
if __name__=='__main__':
    try:
        q=json.loads(sys.stdin.buffer.readline())
        data=sys.stdin.buffer.read()
        if q['mode'] in ('Create PDF','Export PDF'):
            import conversion,contextlib,io
            try:
                with contextlib.redirect_stdout(io.StringIO()):
                    m.TOOLS.mupdf_display_errors(False)
                    m.TOOLS.mupdf_display_warnings(False)
                    out=b'FOLIO-FILE\n'+conversion.convert(data,q)
            except conversion.ConversionError as exc:
                raise EditError(str(exc),'invalidData')
            except Exception:
                raise EditError('Conversion failed. Check that the file is readable and unlocked. Try a different format or use Print in the source app.','invalidData')
        else:
            out=edit(m.open(stream=data,filetype='pdf'),q)
        sys.stdout.buffer.write(out if isinstance(out,bytes) else json.dumps(out).encode())
    except EditError as e:
        sys.stdout.write(json.dumps(dict(error=str(e), reason=e.reason)))
    except Exception:
        sys.stdout.write(json.dumps(dict(error='The PDF engine could not complete this edit.', reason='unexpected')))
