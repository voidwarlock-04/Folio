"""A bounded reader for direct edits to PDF page content streams."""
import math
import re
import zlib
import pymupdf as m


class Unsupported(ValueError):
    pass


def page_space(page):
    # Preserve the crop offset even on rotated pages.
    crop, media = page.cropbox, page.mediabox
    scale = (page.rect * page.derotation_matrix).width / crop.width
    return m.Matrix(scale,0,0,-scale,-crop.x0*scale,(media.y1-crop.y0)*scale)


def patch(page,data,changes):
    """Copy on write even when pages share the original content streams."""
    result,prev = bytearray(),0
    for start,end,replacement in sorted(changes):
        if not prev <= start <= end <= len(data):
            raise Unsupported('Ambiguous overlapping operators.')
        result.extend(data[prev:start])
        result.extend(replacement)
        prev = end
    result.extend(data[prev:])
    doc = page.parent
    ref = doc.get_new_xref()
    doc.update_object(ref,'<<>>')
    doc.update_stream(ref,bytes(result))
    page.set_contents(ref)


def num(value):
    if not math.isfinite(value) or abs(value)>1e10:
        raise Unsupported('Invalid coordinates.')
    return ('%.9f' % value).rstrip('0').rstrip('.').encode()


def numbers(values):
    return b' '.join(map(num,values))


_SKIP = re.compile(rb'(?:[\x00\t\n\f\r ]+|%[^\r\n]*)+')
_WORD = re.compile(rb'/?[^\x00\t\n\f\r ()<>\[\]{}/%]+')
_LIT = re.compile(rb'[()\\]')
_NUM = rb'[+-]?(?:\d+(?:\.\d*)?|\.\d+)'
_PAIR = _NUM + rb'\s+' + _NUM + rb'\s+'
_LINE = _PAIR + rb'm\s+' + _PAIR + rb'l\s+S(?=[\x00\s/%\[\]<>()]|$)'
_LINES = re.compile(rb'(?:' + _LINE + rb'\s*){1,4096}')
_SINGLE = re.compile(_LINE)
_NUMERIC = re.compile(_NUM)


def token(data,i):
    skip = _SKIP.match(data,i)
    if skip:
        i = skip.end()
    if i == len(data):
        return None,i,i
    a = data[i:i+1]
    if a == b'(':
        depth,j = 1,i+1
        while depth:
            part = _LIT.search(data,j)
            if not part:
                raise Unsupported('Incomplete string.')
            j = part.end()
            if part[0] == b'\\':
                j += 1
            else:
                depth += 1 if part[0] == b'(' else -1
    elif data[i:i+2] in (b'<<',b'>>'):
        j = i+2
    elif a==b'<':
        j = data.find(b'>',i)+1
        if not j:
            raise Unsupported('Incomplete hex string.')
    elif a in (b'[',b']'):
        j = i+1
    else:
        word = _WORD.match(data,i)
        if not word:
            raise Unsupported('Unknown syntax in page stream.')
        j = word.end()
    return data[i:j],i,j


def skip_image(data,i):
    # Never interpret image pixels as editable page operators.
    start = i
    while i<len(data):
        key,_,i = token(data,i)
        if key == b'ID':
            break
    else:
        raise Unsupported('Missing inline image data.')
    params = data[start:i]
    i += 2 if data[i:i+2]==b'\r\n' else 1
    fmt = re.search(rb'/(?:F|Filter)\s*(?:\[\s*)?/(\w+)',params)
    if fmt and fmt[1] in (b'Fl',b'FlateDecode'):
        inflate = zlib.decompressobj()
        remaining = 64 << 20
        while not inflate.eof and i<len(data) and remaining>0:
            chunk = data[i:i+4096]
            remaining -= len(inflate.decompress(chunk,remaining))
            i += len(chunk)-len(inflate.unused_data)
        if not inflate.eof or remaining<=0:
            raise Unsupported('Cannot isolate this inline image.')
    elif not fmt and not re.search(rb'/(?:F|Filter)(?!\w)',params):
        def param(key):
            match = re.search(rb'/(?:'+key+rb')\s+(\d+)',params)
            if not match:
                raise Unsupported('Unknown inline image dimensions.')
            return int(match[1])
        cs = re.search(rb'/(?:CS|ColorSpace)\s*/(\w+)',params)
        channels = {b'G':1,b'DeviceGray':1,b'RGB':3,b'DeviceRGB':3,
                    b'CMYK':4,b'DeviceCMYK':4}.get(cs[1] if cs else b'')
        if not channels:
            raise Unsupported('Unknown inline image color space.')
        i += ((param(b'W|Width')*param(b'BPC|BitsPerComponent')*channels+7)//8)*param(b'H|Height')
    else:
        raise Unsupported('Unsupported inline image filter.')
    if i>=len(data):
        raise Unsupported('Invalid image length.')
    end,_,i = token(data,i)
    if end!=b'EI':
        raise Unsupported('Invalid inline image boundary.')
    return i


def operators(data,paths=False):
    i,start,operands,stack = 0,0,[],[]
    while i<len(data):
        if not stack and not operands:
            skip = _SKIP.match(data,i)
            if skip:
                i = skip.end()
            # Skip large groups of independent CAD lines in text mode.
            match = (_SINGLE if paths else _LINES).match(data,i)
            if match:
                if paths:
                    yield b'line',match[0].split(),i,match.end()
                i = match.end()
                continue
        t,pos,i = token(data,i)
        if t is None:
            break
        if not operands:
            start = pos
        if t in (b'[',b'<<'):
            stack.append(b']' if t==b'[' else b'>>')
        elif t in (b']',b'>>'):
            if not stack or stack.pop()!=t:
                raise Unsupported('Invalid array or dictionary.')
        elif not stack and t[:1] not in (b'/',b'(',b'<') and not _NUMERIC.fullmatch(t) and t not in (b'true',b'false',b'null'):
            if t==b'BI':
                i = skip_image(data,i)
            yield t,operands,start,i
            operands = []
            continue
        operands.append(t)
    if stack or operands:
        raise Unsupported('Incomplete page stream.')


def decode_string(token):
    if token[:1]==b'<':
        digits = b''.join(token[1:-1].split())
        return bytes.fromhex((digits+b'0'*(len(digits)%2)).decode())
    if token[:1]!=b'(':
        raise Unsupported('Expected a PDF string.')
    escapes = {b'n':b'\n',b'r':b'\r',b't':b'\t',b'b':b'\b',b'f':b'\f',b'\n':b''}
    def unescape(match):
        val = match[1]
        if val.isdigit():
            return bytes([int(val,8)&255])
        return escapes.get(val,val)
    s = token[1:-1].replace(b'\r\n',b'\n').replace(b'\r',b'\n')
    return re.sub(rb'\\([0-7]{1,3}|.)',unescape,s,flags=re.S)

