import sys,json,os
sys.path.insert(0,os.path.dirname(__file__))
import pymupdf as m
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

def edit(d,q):
    p=d[q['page']]
    point=m.Point(q['x'],q['y'])
    box=p.rect*p.derotation_matrix
    mode=q['mode']
    check(not any(a.type[0]==12 for a in p.annots()),'This page has pending redactions.', 'redactions')
    if mode in ('Edit Text','Add Text'):
        blocks=p.get_text('dict',flags=m.TEXTFLAGS_DICT & ~m.TEXT_PRESERVE_IMAGES)['blocks']
        allspans=[(b,i,s) for b in blocks for i,l in enumerate(b.get('lines',[])) for s in l['spans']]
        if mode=='Add Text':
            group=[]
            r=m.Rect(point.x,point.y,point.x+q['width'],point.y+q['size'])
            name='Helvetica'
            buf=None
            s=dict(size=q['size'],origin=(point.x,point.y+.8*q['size']),color=0)
        else:
            hits=[t for t in allspans if point in m.Rect(t[2]['bbox'])]
            if not hits and q.get("allowEmpty") and "text" not in q and "path" not in q: return dict(empty=True)
            check(len(hits)==1,'Click on one horizontal text run.', 'noTextHit')
            b,i,s=hits[0]
            lines=b['lines']
            check(lines[i]['dir']==(1,0),'Rotated text is unsupported.', 'unsupportedOrientation')
            group=[s]
            for step in (-1,1):
                j=i+step
                while len(lines[i]['spans'])==1 and 0<=j<len(lines):
                    l=lines[j]
                    if len(l['spans'])!=1 or l['dir']!=(1,0): break
                    t=l['spans'][0]
                    prev=lines[j-step]['spans'][0]
                    gap=(t['origin'][1]-prev['origin'][1])*step
                    if any(t[k]!=s[k] for k in ('font','size','color','flags')) or abs(t['origin'][0]-s['origin'][0])>2 or not .8*s['size']<gap<1.65*s['size']: break
                    group.insert(0,t) if step<0 else group.append(t)
                    j+=step
            s=group[0]
            r=m.Rect(s['bbox'])
            for t in group: r.include_rect(t['bbox'])
            old=' '.join(t['text'].strip() for t in group)
            name=s['font'].split('+')[-1]
            match=[a for a in p.get_fonts(full=True) if a[3].split('+')[-1]==name]
            buf=None
            if not match: match=[a for a in p.get_fonts(full=True) if a[1] in ("ttf","otf") and psname(d.extract_font(a[0])[3])==name]
            if match and len(set(d.extract_font(a[0])[3] for a in match))==1:
                buf=d.extract_font(match[0][0])[3] or None
            if 'text' not in q:
                import base64
                return dict(text=old,leading=(group[1]["origin"][1]-s["origin"][1])/s["size"] if len(group)>1 else 1.22,size=s['size'],rect=list(r),width=r.width,font=name,color=s['color'],
                            embedded=base64.b64encode(buf).decode() if buf else '')
        others=[m.Rect(t['bbox']) for _,_,t in allspans if t not in group]
        text=q['text']
        size=q['size']
        check(1<=size<=300,'Choose a size between 1 and 300 pt.', 'invalidSize')
        x,y=q.get('anchor',[r.x0,r.y0])
        width=q.get('width',box.x1-x)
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
            with open(q['local'],'rb') as f: local=f.read()
            if psname(local)==name:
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
        baseline=y+(s['origin'][1]-r.y0)*size/s['size']
        rows=[]
        endings=set()
        for para in text.splitlines():
            row=''
            for word in para.split():
                test=(row+' '+word).strip()
                if row and font.text_length(test,fontsize=size)>width+.25:
                    rows.append(row)
                    row=word
                else: row=test
                check(font.text_length(row,fontsize=size)<=width+.25,'A word exceeds the frame. Increase width or reduce type size.', 'editOutsidePage')
            rows.append(row)
            endings.add(len(rows)-1)
        offsets=[]
        for j,row in enumerate(rows):
            advance=font.text_length(row,fontsize=size)
            gap=width-advance
            left=x+({1:gap/2,2:gap}.get(align,0))
            spread=gap/row.count(' ') if align==3 and j not in endings and ' ' in row else 0
            offsets.append((left,spread))
        for j,row in enumerate(rows):
            if not row: continue
            top=y+j*leading*size
            left,spread=offsets[j]
            target=m.Rect(left,top,x+width if spread else left+font.text_length(row,fontsize=size),top+size)
            check(box.contains(target) and not any(target.intersects(t) for t in others),'Reflow would overlap other text or leave the page.', 'overlap')
        for t in group:
            a=m.Rect(t['bbox'])
            inner=a+(.05,a.height*.35,-.05,-a.height*.35)
            check(not inner.is_empty and not any(inner.intersects(z) for z in others),'Text overlaps another run.', 'overlap')
            p.add_redact_annot(inner,fill=False)
        if group: p.apply_redactions(images=0,graphics=0,text=0)
        if buf and rows:
            import uuid
            name='Folio'+uuid.uuid4().hex
            p.insert_font(fontname=name,fontbuffer=buf)
        for j,row in enumerate(rows):
            if not row: continue
            left,spread=offsets[j]
            for piece in (row.split() if spread else [row]):
                p.insert_text((left,baseline+j*leading*size),piece,fontname=name,fontsize=size,color=color)
                left+=font.text_length(piece+' ',fontsize=size)+spread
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
        out=edit(m.open(stream=sys.stdin.buffer.read(),filetype='pdf'),q)
        sys.stdout.buffer.write(out if isinstance(out,bytes) else json.dumps(out).encode())
    except EditError as e:
        sys.stdout.write(json.dumps(dict(error=str(e), reason=e.reason)))
    except Exception:
        sys.stdout.write(json.dumps(dict(error='The PDF engine could not complete this edit.', reason='unexpected')))
