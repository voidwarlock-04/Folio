"""Select and edit independent painted paths, excluding clipping and forms."""
import math
import zlib
import pymupdf as m
from pdfops import page_space, patch, num, numbers, operators, Unsupported

_PAINT = {b'S',b's',b'f',b'F',b'f*',b'B',b'B*',b'b',b'b*'}
_GEOMETRY = {b'm':2,b'l':2,b'c':6,b'v':4,b'y':4,b'h':0,b're':4}


def geometry(items, ctm):
    """Canonical page-space path for overlay and conservative bounds."""
    path = []
    prev = first = None
    for op, args in items:
        vals = list(map(float,args))
        if len(vals) != _GEOMETRY[op]:
            raise Unsupported('Invalid path coordinates.')
        if op == b're':
            x,y,w,h = vals
            points = [m.Point(a,b)*ctm for a,b in ((x,y),(x+w,y),(x+w,y+h),(x,y+h))]
            first = prev = list(points[0])
            path.append(['m',*first])
            path.extend(['l',*pt] for pt in points[1:])
            path.append(['h'])
        elif op == b'h':
            path.append(['h'])
            prev = first
        else:
            flat = [u for x,y in zip(vals[::2],vals[1::2]) for u in m.Point(x,y)*ctm]
            if op == b'm':
                first = flat
            if op == b'v':
                flat = prev + flat
            if op == b'y':
                flat += flat[-2:]
            path.append([('c' if len(flat)==6 else op.decode()), *flat])
            prev = flat[-2:]
    return path


def segments(path):
    p = first = None
    for command in path:
        op = command[0]
        if op == 'm':
            p = first = command[1:]
        elif op == 'c' and p:
            x,y = p
            x1,y1,x2,y2,x3,y3 = command[1:]
            for j in range(1,17):
                t = j/16
                a,b,c,d = (1-t)**3,3*t*(1-t)**2,3*t*t*(1-t),t**3
                end = (a*x+b*x1+c*x2+d*x3,a*y+b*y1+c*y2+d*y3)
                yield (*p,*end)
                p = end
        elif p:
            end = first if op == 'h' else command[1:]
            yield (*p,*end)
            p = end


def distance(x,y,x0,y0,x1,y1):
    dx,dy = x1-x0,y1-y0
    length = dx*dx+dy*dy
    t = min(1,max(0,((x-x0)*dx+(y-y0)*dy)/length)) if length else 0
    return math.hypot(x-x0-t*dx,y-y0-t*dy)


def select_paths(page, data, q):
    x,y = q['x'],q['y']
    tol = min(8,max(.01,q.get('tolerance',2)))
    area = q.get('area')
    l,t,r,b = area or (x-tol,y-tol,x+tol,y+tol)
    ctm,stack,width = page_space(page),[],1
    a0,a1,a2,a3,a4,a5 = ctm
    items = []
    safe, inside_text = True, False
    hits = []
    best, total = tol, 0
    for op,args,start,end in operators(data,paths=True):
        if op == b'BT':
            inside_text = True
        elif op == b'ET':
            inside_text = False
        if inside_text:
            continue
        if op == b'line':
            if items:
                items,safe = [],True
                continue
            x0,y0,x1,y1 = float(args[0]),float(args[1]),float(args[3]),float(args[4])
            ax,ay = x0*a0+y0*a2+a4,x0*a1+y0*a3+a5
            bx,by = x1*a0+y1*a2+a4,x1*a1+y1*a3+a5
            if ((ax<l and bx<l) or (ax>r and bx>r) or
                    (ay<t and by<t) or (ay>b and by>b)):
                continue
            path = [['m',ax,ay],['l',bx,by]]
            paint = b'S'
        elif op in _GEOMETRY:
            if not items:
                path_start = start
                safe = op in (b'm',b're')
            items.append((op,args))
            continue
        elif op in _PAINT or op==b'n':
            parts,items = items,[]
            if op==b'n' or not safe or not parts or args:
                continue
            path = geometry(parts,ctm)
            if op in (b's',b'b',b'b*'):
                path.append(['h'])
            paint,start = op,path_start
        else:
            if items:
                safe = False  # e.g. a path that also changes the clip (W)
            if op == b'q':
                stack.append((ctm,width))
            elif op == b'Q':
                ctm,width = stack.pop()
                a0,a1,a2,a3,a4,a5 = ctm
            elif op == b'cm':
                ctm = m.Matrix(*map(float,args))*ctm
                a0,a1,a2,a3,a4,a5 = ctm
            elif op == b'w':
                width = float(args[0])
            continue
        if abs(a0*a3-a1*a2)<1e-12:
            continue
        xs = [u for item in path for u in item[1::2]]
        ys = [v for item in path for v in item[2::2]]
        if not xs:
            continue
        bounds = [min(xs),min(ys),max(xs),max(ys)]
        if area:
            if not (bounds[0]>=l and bounds[1]>=t and bounds[2]<=r and bounds[3]<=b):
                continue
            total += len(path)
            if total > 12000 or len(hits)>=2000:
                raise Unsupported('Select a smaller group of paths.')
        else:
            if bounds[2]<l or bounds[3]<t or bounds[0]>r or bounds[1]>b:
                continue
            dist = min((distance(x,y,*seg) for seg in segments(path)),default=math.inf)
            if dist>best:
                continue
            hits = []
            best = dist
        hits.append((start,end,path,paint,ctm,width,bounds))
    if stack or items or inside_text:
        raise Unsupported('Incomplete graphics state.')
    if not hits:
        raise Unsupported('No independent page paths found. Zoom in or select a tighter group. Images and shared forms are excluded.')
    return hits


def vector_selection(page,q):
    import hashlib
    data = page.read_contents()
    hits = select_paths(page,data,q)
    signature = hashlib.sha256()
    paths = []
    for i,j,path,paint,ctm,width,bounds in hits:
        signature.update(data[i:j])
        signature.update(numbers(ctm))
        paths.extend(path)
    identity = signature.hexdigest()
    if q.get('selection') and q['selection'] != identity:
        raise Unsupported('The selected paths have changed. Select them again.')
    l,t,r,b = [fn(h[-1][k] for h in hits) for k,fn in enumerate((min,min,max,max))]
    straight = len(paths)==2 and paths[0][0]=='m' and paths[1][0]=='l' and paint==b'S'
    info = dict(rect=[l,t,r,b],paths=paths,count=len(hits),selection=identity,straight=straight,
                strokeWidth=width*math.sqrt(abs(ctm.a*ctm.d-ctm.b*ctm.c)),
                stroked=all(h[3] not in (b'f',b'F',b'f*') for h in hits))
    if q['mode']=='Outlined Text':
        # The paths no longer encode a font or Unicode. Use their physical
        # cap height as an initial estimate for editable replacement type.
        if not q.get('area') or r-l<.1 or b-t<.1:
            raise Unsupported('Drag a box around the complete outlines of one horizontal label.')
        local = m.Rect(l,t,r,b)*m.Matrix(page.rotation)
        size = min(300,max(1,local.height/.72))
        info.update(text='',font='Helvetica',color=0,size=size,angle=page.rotation,
                    rect=[local.x0,local.y0,local.x1,local.y0+size],width=local.width,
                    sheet=True,outlineReplacement=True)
    return data,hits,info


def change_vectors(page,q,selection):
    data,hits,info = selection
    changes = []
    pagebox = page.rect*page.derotation_matrix
    for start,end,path,paint,ctm,width,bounds in hits:
        if q.get('delete') or q['mode']=='Outlined Text':
            changes.append((start,end,b' '))
            continue
        inverse = ~ctm
        original = data[start:end]
        ops = [b'q']
        if 'endpoints' in q:
            if not info['straight']:
                raise Unsupported('This is not an independent line.')
            x,y,u,v = q['endpoints']
            if not (0<=x<=pagebox.width and 0<=y<=pagebox.height and
                    0<=u<=pagebox.width and 0<=v<=pagebox.height and math.hypot(x-u,y-v)>.001):
                raise Unsupported('Keep both ends inside the page.')
            # Recoloring or changing weight must leave endpoint precision alone.
            if q['endpoints'] != path[0][1:]+path[1][1:]:
                def endpoint(a,b):
                    return numbers((a*inverse.a+b*inverse.c+inverse.e,
                                    a*inverse.b+b*inverse.d+inverse.f))
                original = endpoint(x,y)+b' m '+endpoint(u,v)+b' l S'
        elif 'delta' in q:
            dx,dy = q['delta']
            l,t,r,b = bounds
            if not (0<=l+dx<=r+dx<=pagebox.width and 0<=t+dy<=b+dy<=pagebox.height):
                raise Unsupported('Keep the selection inside the page.')
            offset = (dx*inverse.a+dy*inverse.c,dx*inverse.b+dy*inverse.d)
            ops.append(b'1 0 0 1 '+numbers(offset)+b' cm')
        if 'weight' in q:
            if not info['stroked'] or not 0<=q['weight']<=100:
                raise Unsupported('Choose a stroke between 0 and 100 pt.')
            scale = math.sqrt(abs(ctm.a*ctm.d-ctm.b*ctm.c))
            ops.append(num(q['weight']/scale)+b' w')
        if 'ink' in q:
            color = numbers(m.sRGB_to_pdf(int(q['ink'])))
            ops.extend([color+b' RG', color+b' rg'])
        changes.append((start,end,b' '.join(ops+[original,b'Q'])))
    patch(page,data,changes)

