"""Identify and edit original text shows without substituting a PDF font."""
import math
import re
from statistics import median
import pymupdf as m
from pdfops import page_space, num, operators, decode_string


def codec(page,name):
    doc = page.parent
    fonts = [f for f in page.get_fonts(full=True) if not f[6] and f[4].encode()==name[1:]]
    if len(fonts)!=1:
        return
    ref,_,kind,family,_,encoding,_ = fonts[0]
    family = family.split('+')[-1]
    def get(key):
        typ,value = doc.xref_get_key(ref,key)
        return doc.xref_object(int(value.split()[0])) if typ=='xref' else value
    table = {}
    typ,value = doc.xref_get_key(ref,'ToUnicode')
    if kind=='Type0' and encoding=='Identity-H' and typ=='xref':
        # Identity-H stores two bytes per CID. Only the ToUnicode mapping and
        # the descendant font's PDF widths are authoritative for this stream.
        desc = int(get('DescendantFonts').strip('[] ').split()[0])
        family = doc.xref_get_key(desc,'BaseFont')[1].lstrip('/').split('+')[-1]
        default = doc.xref_get_key(desc,'DW')[1]
        dw = 1000 if default=='null' else float(default)
        key,w = doc.xref_get_key(desc,'W')
        if key=='xref':
            w = doc.xref_object(int(w.split()[0]))
        widths = {}
        if w!='null':
            tokens = re.findall(r'\[|\]|[^\s\[\]]+',w)[1:-1]
            index = 0
            while index<len(tokens):
                start = int(tokens[index])
                index += 1
                if tokens[index]=='[':
                    index += 1
                    while tokens[index]!=']':
                        widths[start] = float(tokens[index])
                        start += 1
                        index += 1
                    index += 1
                else:
                    last,width = int(tokens[index]),float(tokens[index+1])
                    if not 0<=start<=last<=65535:
                        return
                    widths.update(dict.fromkeys(range(start,last+1),width))
                    index += 2
        pdf = m._as_pdf_document(doc)
        cm = m.mupdf.pdf_load_embedded_cmap(pdf,m.mupdf.pdf_new_indirect(pdf,int(value.split()[0]),0))
        for code in range(1,65536):
            u = m.mupdf.pdf_lookup_cmap(cm,code)
            if 32<=u<=0x10ffff and not 0xd800<=u<=0xdfff and u!=0xfffd:
                table[code] = (chr(u),widths.get(code,dw))
    elif kind in ('TrueType','Type1') and typ=='xref':
        pdf = m._as_pdf_document(doc)
        cm = m.mupdf.pdf_load_embedded_cmap(pdf,m.mupdf.pdf_new_indirect(pdf,int(value.split()[0]),0))
        widths = get('Widths').strip('[] \n').split()
        for code,width in enumerate(widths,int(get('FirstChar'))):
            u = m.mupdf.pdf_lookup_cmap(cm,code)
            if code<=255 and 32<=u<=0x10ffff and not 0xd800<=u<=0xdfff:
                table[code] = (chr(u),float(width))
    elif family in m.Base14_fontnames and encoding=='WinAnsiEncoding' and get('Widths')=='null':
        font = m.Font(fontname=family)
        for code in range(32,256):
            char = bytes([code]).decode('cp1252','ignore')
            if char and font.has_glyph(ord(char)):
                table[code] = (char,round(font.glyph_advance(ord(char))*1000))
    if table:
        return family,table,2 if kind=="Type0" else 1


def original_show(page,span,angle):
    """Match decoded characters, face, direction, em and transformed origin."""
    if not span['text'] or span['text']!=span['text'].strip() or span.get('alpha',255)!=255:
        return
    data = page.read_contents()
    ctm,state,stack = page_space(page),dict(tc=0,tw=0,tz=1,rise=0,render=0),[]
    keys = {b'Tc':'tc',b'Tw':'tw',b'TL':'leading',b'Tr':'render',b'Ts':'rise',b'Tz':'tz'}
    fonts,candidates = {},[]
    matrix = line = partial = None
    for op,args,start,end in operators(data):
        if op==b'q':
            stack.append((ctm,state.copy()))
        elif op==b'Q':
            ctm,state = stack.pop()
        elif op==b'cm':
            ctm = m.Matrix(*map(float,args))*ctm
        elif op==b'BT':
            matrix = line = m.Matrix(1,1)
        elif op==b'ET':
            matrix = line = partial = None
        elif op==b'Tf':
            state['name'],state['size'] = args[0],float(args[1])
        elif op in keys:
            state[keys[op]] = float(args[0])/(100 if op==b'Tz' else 1)
        elif op==b'Tm':
            matrix = line = m.Matrix(*map(float,args))
        elif op in (b'Td',b'TD',b'T*') and line is not None:
            x,y = map(float,args) if op!=b'T*' else (0,-state.get('leading',0))
            if op==b'TD':
                state['leading'] = -y
            matrix = line = m.Matrix(1,0,0,1,x,y)*line
        elif op in (b"'",b'"'):
            matrix = line = partial = None
        elif op in (b'Tj',b'TJ') and matrix is not None:
            name,size,tz = state.get('name'),state.get('size',0),state['tz']
            if name and name not in fonts:
                fonts[name] = codec(page,name)
            face = fonts.get(name)
            if not face or size<=0 or tz<=0:
                matrix = partial = None
                continue
            family,table,step = face
            state["step"] = step
            codes,slots,cursor = [],[],0
            for item in (args if op==b'Tj' else args[1:-1]):
                if item[:1] in (b'(',b'<'):
                    raw = decode_string(item)
                    if len(raw)%step:
                        cursor = math.nan
                        break
                    for i in range(0,len(raw),step):
                        code = int.from_bytes(raw[i:i+step],'big')
                        if code not in table:
                            cursor = math.nan
                            break
                        slots.append(cursor)
                        codes.append(code)
                        cursor += table[code][1] + (state['tc']+(state['tw'] if code==32 and step==1 else 0))*1000/size
                else:
                    cursor -= float(item)
            if not math.isfinite(cursor):
                matrix = partial = None
                continue
            transform = matrix*ctm
            matrix = m.Matrix(1,0,0,1,cursor*size*tz/1000,0)*matrix
            if family!=span['font'].split('+')[-1] or not codes or state['render']!=0:
                partial = None
                continue
            value = ''.join(table[c][0] for c in codes)
            point = m.Point(slots[0]*size*tz/1000,state['rise'])*transform
            if point.distance_to(span['origin'])<=.04:
                partial = []
            if partial is None:
                continue
            a,b,c,d,_,_ = transform
            h,v = math.hypot(a,b),math.hypot(c,d)
            if min(h,v)<=0 or abs(a*c+b*d)>.0002*h*v or a*d-b*c>=0:
                partial = None
                continue
            em,scale = size*v,tz*h/v
            direction = math.degrees(math.atan2(-b,a))
            if abs((direction-angle+180)%360-180)>.01 or abs(span['size']-em*math.sqrt(scale))>.02:
                partial = None
                continue
            part = Show(data,start,end,table,codes,slots,cursor,em,scale,state.copy())
            dx,dy = (point-m.Point(span['origin']))*m.Matrix(angle)
            if (abs(dy)>.12*em or (partial and (dx<=partial[-1][0] or
                    name!=partial[0][1].state['name'] or abs(em-partial[0][1].em)>.001 or
                    abs(scale-partial[0][1].scale)>.001))):
                partial = None
                continue
            partial.append((dx,part,value))
            decoded = ''.join(run[2] for run in partial)
            if decoded==span['text']:
                if len(partial)==1:
                    candidates.append(part)
                else:
                    # CAD exporters often emit Tj + Td separately per digit.
                    combined = Show(data,start,end,table,
                                    [c for _,part,_ in partial for c in part.codes],
                                    [x/part.unit+s-part.slots[0] for x,part,_ in partial for s in part.slots],
                                    0,em,scale,state.copy())
                    combined.parts = [part for _,part,_ in partial]
                    candidates.append(combined)
                partial = None
            elif not span['text'].startswith(decoded):
                partial = None
    if len(candidates)==1:
        return candidates[0]


class Show:
    def __init__(self,data,start,end,table,codes,slots,cursor,em,scale,state):
        self.data,self.start,self.end = data,start,end
        self.table,self.codes,self.slots,self.cursor = table,codes,slots,cursor
        self.em,self.scale,self.state = em,scale,state
        self.parts = []
        self.encode = {char:k for k,(char,width) in table.items() if width>0}
        self.encode.update({table[c][0]:c for c in codes})
        self.unit = em*scale/1000
        self.extra = [b-a-self.advance(c) for a,b,c in zip(slots,slots[1:],codes)]
        self.tracking = median(self.extra) if self.extra else 0

    def advance(self,code):
        return self.table[code][1] + 1000*(self.state['tc']+(self.state['tw'] if code==32 and self.state['step']==1 else 0))/self.state['size']

    def metadata(self):
        return dict(scale=self.scale,slots=[(x-self.slots[0])*self.unit for x in self.slots],
                    advances={c:(self.advance(k)+self.tracking)*self.unit for c,k in self.encode.items()},
                    originalShow=True)

    def replacement(self,text):
        if any(char not in self.encode for char in text):
            return None
        if self.parts:
            if len(text)!=len(self.codes):
                return None
            changes,index,width = [],0,0
            for part in self.parts:
                chunk,advance = part.replacement(text[index:index+len(part.codes)])
                changes.extend(chunk)
                width = max(width,self.slots[index]*self.unit+advance)
                index += len(part.codes)
            return changes,width
        # Preserve original slots at equal length and measured tracking for
        # insertions. Restore the cursor for subsequent relative text shows.
        tokens,cursor,pos,width = [],0,self.slots[0],0
        for i,char in enumerate(text):
            code = self.encode[char]
            if i<len(self.codes) and char==self.table[self.codes[i]][0]:
                code = self.codes[i]
            if len(text)==len(self.codes):
                pos = self.slots[i]
            if abs(pos-cursor)>1e-8:
                tokens.append(num(cursor-pos))
            tokens.append((b'<%04x>' if self.state['step']==2 else b'<%02x>') % code)
            cursor = pos+self.advance(code)
            gap = self.extra[i] if i<len(self.extra) and code==self.codes[i] else self.tracking
            pos = cursor+gap
            width = max(width,(cursor-self.slots[0])*self.unit)
        if abs(cursor-self.cursor)>1e-8:
            tokens.append(num(cursor-self.cursor))
        replacement = b'['+b' '.join(tokens)+b'] TJ'
        return [(self.start,self.end,replacement)],width

