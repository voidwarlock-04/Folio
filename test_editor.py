"""Exercise text reflow and image resizing on a synthetic document."""
import pymupdf as pdf
from edit import edit

doc = pdf.open()
page = doc.new_page()
page.insert_text((28,44), "First line\nsecond line", fontsize=16, lineheight=1.2)
pix = pdf.Pixmap(pdf.csRGB, pdf.IRect(0,0,100,50), False)
pix.set_rect(pix.irect, (20,130,200))
page.insert_image(pdf.Rect(28,200,128,250), pixmap=pix)
query = dict(page=0, mode="Edit Text", x=35, y=40)
assert "second" in edit(doc, query)["text"]
data = edit(doc, dict(query, text="Revised text wrapping across several lines.", size=18, width=150))
doc = pdf.open(stream=data, filetype="pdf")
assert len(doc[0].get_text().splitlines()) >= 3
assert "First" not in doc[0].get_text()
data = edit(doc, dict(page=0, mode="Edit Image", x=50, y=210,
                      target=[28,190,228,290], path=""))
doc = pdf.open(stream=data, filetype="pdf")
assert doc[0].get_image_info()[0]["bbox"] == (28,190,228,290)
assert "Revised" in doc[0].get_text()
print("Text and image round trip passed")

# Check actual PDF coordinates and glyph runs, not only the Swift preview.
for alignment in range(4):
    sample = pdf.open()
    sample.new_page(width=420, height=500)
    cmd = dict(mode="Add Text", page=0, x=20, y=40, width=220, size=16,
               face="HelveticaNeue-Bold", fontPath="/System/Library/Fonts/HelveticaNeue.ttc",
               text="Blue text flows across a narrow paragraph frame.",
               alignment=alignment, leading=1.5, color=0x1056ff)
    saved = pdf.open(stream=edit(sample,cmd),filetype="pdf")
    spans = [s for block in saved[0].get_text("dict")["blocks"]
             for line in block["lines"] for s in line["spans"]]
    assert all(s["font"]=="HelveticaNeue-Bold" and s["color"]==0x1056ff for s in spans)
    baseline = spans[0]["origin"][1]
    assert any(abs(s["origin"][1]-baseline-24)<.2 for s in spans)
    first = [s["bbox"] for s in spans if abs(s["origin"][1]-baseline)<.2]
    left, right = min(b[0] for b in first), max(b[2] for b in first)
    if alignment == 0: assert abs(left-20) < .25
    if alignment == 1: assert abs((left+right)/2-130) < .25
    if alignment == 2: assert abs(right-240) < .25
    if alignment == 3: assert abs(left-20)<.25 and abs(right-240)<.25
print("Saved style, line spacing and all four alignments passed")

# A synthetic plot with real vector lines, closely spaced callouts, a rotated
# media box and an arbitrary text matrix. Never use a customer PDF in CI.
import json
from edit import EditError, verify_removal, text_angle, text_blocks, line_box

for angle in (0,90,180,270,32,118):
    drawing = pdf.open()
    p = drawing.new_page(width=1440,height=2060)
    p.set_rotation(90)
    p.draw_line((760,980),(840,1040),color=(0,0,1))
    origin = pdf.Point(800,1000)
    matrix = pdf.Matrix(.82,1)*pdf.Matrix(angle)
    p.insert_text(origin,"AB-51",fontsize=6,morph=(origin,matrix))
    neighbor = origin + pdf.Point(0,7)*pdf.Matrix(-angle)
    p.insert_text(neighbor,"AB-52",fontsize=6,morph=(neighbor,matrix))
    p.insert_text((120,210),"Other",fontsize=8)
    cache = json.dumps(edit(drawing,dict(mode='Index Text',page=0)))
    rows = [(l,s) for b in json.loads(cache)['blocks'] for l in b['lines'] for s in l['spans']]
    line,run = next((l,s) for l,s in rows if s['text']=='AB-51')
    frame = line_box(line,run)
    center = (frame.tl+frame.br)*.5*pdf.Matrix(-text_angle(line))
    hit = dict(mode='Edit Text',page=0,x=center.x,y=center.y,index=cache)
    found = edit(drawing,hit)
    assert found['sheet'] and found['text']=='AB-51' and abs((found['angle']-angle+180)%360-180)<.01
    data = edit(drawing,dict(hit,text='AB-61',width=found['width'],size=found['size']))
    updated = pdf.open(stream=data,filetype='pdf')
    page = updated[0]
    assert page.rotation==90 and len(page.get_cdrawings())==1
    labels = [(l,s) for b in text_blocks(page) for l in b['lines'] for s in l['spans']]
    assert sorted(s['text'] for _,s in labels)==['AB-52','AB-61','Other']
    l,s = next((l,s) for l,s in labels if s['text']=='AB-61')
    assert abs((text_angle(l)-angle+180)%360-180)<.01
    assert pdf.Point(s['origin']).distance_to(origin)<.04
    # Add text in the on-screen reading direction of a rotated sheet.
    more=edit(updated,dict(mode='Add Text',page=0,x=400,y=1100,text='Plan',size=9,width=80))
    out=pdf.open(stream=more,filetype='pdf')
    assert any(text_angle(l)==90 and s['text']=='Plan' for b in text_blocks(out[0]) for l in b['lines'] for s in l['spans'])

try:
    verify_removal([('A',(4,5)),('B',(4,6))],[],[dict(text='A',origin=(4,5),size=5)],pdf.Matrix(0),[pdf.Rect(2,1,8,6)])
    raise AssertionError('Unexpected neighboring glyph removal accepted')
except EditError as e:
    assert e.reason=='overlap'
print('Rotated and condensed labels, text index, vector preservation and neighbor protection passed')

# PDF text shows with non-uniform tracking, an encoded literal, rotation and
# distinct per-letter baseline offsets. Ensure later relative text cannot move.
from pdfops import patch, operators

def content_doc(stream):
    doc = pdf.open()
    p = doc.new_page(width=1440,height=1800)
    p.insert_font(fontname='helv')
    patch(p,b'',[(0,0,stream)])
    return doc

def positions(p):
    return [(r['font'],r['size'],c[2]) for r in p.get_texttrace() for c in r['chars']]

for source in (br'[(A) -72 (1) 15 (\062) -25 <33>] TJ',
               b'(A) Tj 4 .02 Td (1) Tj 3 -.04 Td (2) Tj 3 .02 Td (3) Tj'):
    stream = b'q BT /helv 8 Tf .64 0 0 1 50 1600 Tm '+source+b' ET Q\n'
    doc = content_doc(stream)
    query = dict(mode='Edit Text',page=0,x=51,y=198)
    found = edit(doc,query)
    assert found['originalShow'] and abs(found['size']-8)<.0001 and abs(found['scale']-.64)<.0001
    assert found['text']=='A123'
    old_positions = positions(doc[0])
    out = edit(doc,dict(query,text='A723',size=found['size'],width=found['width']))
    after = pdf.open(stream=out,filetype='pdf')
    assert positions(after[0])==old_positions
    assert edit(after,query)['text']=='A723'
    assert len(after[0].get_fonts())==1
    try:
        edit(after,dict(query,text='A漢23',size=found['size'],width=found['width']))
        raise AssertionError('Implicit substitution accepted')
    except EditError as error:
        assert error.reason=='unsupportedFont'

doc = pdf.open()
p = doc.new_page(width=720,height=480)
p.insert_font(fontname='Embedded',fontfile='/System/Library/Fonts/HelveticaNeue.ttc')
pt = pdf.Point(120,125)
p.insert_text(pt,'ABCD',fontname='Embedded',fontsize=12,morph=(pt,pdf.Matrix(.64,1)))
query = dict(x=124,y=123,mode='Edit Text',page=0)
hit = edit(doc,query)
assert hit.get('originalShow') and abs(hit['size']-12)<.0001
old_positions = positions(p)
result = edit(doc,dict(query,text='A7CD',width=hit['width'],size=hit['size']))
after = pdf.open(stream=result,filetype='pdf')
assert positions(after[0])==old_positions and after[0].get_text().strip()=='A7CD'
print('Single-byte and Identity-H glyph positions, custom spacing and embedded font retention passed')

# A compound glyph with a hole, a curved glyph, an unrelated line crossing
# the selection, a clip and fake drawing commands inside comments and strings.
drawing_stream = (b'q 0 0 1440 1800 re W n 0 0 1 RG 1 w 40 1600 m 300 1600 l S Q\n'
                  b'q 1 0 0 1 60 1590 cm 0 0 16 18 re 4 4 8 10 re f* '
                  b'20 0 m 40 0 40 18 20 18 c h f Q\n'
                  b'% 60 1600 m 70 1600 l S\nBT /helv 12 Tf 30 1350 Td (60 1600 m 70 1600 l S) Tj ET\n')
doc = content_doc(drawing_stream)
doc[0].set_rotation(90)
q = dict(page=0,mode='Linework',x=100,y=200,tolerance=1)
info = edit(doc,q)
assert info['straight'] and info['rect']==[40,200,300,200]
new = edit(doc,dict(q,selection=info['selection'],apply=True,ink=0x1056ff,weight=2.75,endpoints=[40,200,308,216]))
changed = pdf.open(stream=new,filetype='pdf')
paths = changed[0].get_cdrawings()
assert len(paths)==3 and paths[0]['items']==[('l',(40,200),(308,216))]
assert abs(paths[0]['width']-2.75)<.001
try:
    edit(changed,dict(q,selection=info['selection'],apply=True,delete=True,tolerance=8))
    raise AssertionError('Accepted a stale selection')
except EditError:
    pass
doc = content_doc(drawing_stream)
area = dict(page=0,mode='Outlined Text',x=55,y=187,area=[55,187,102,215])
info = edit(doc,area)
assert info['count']==2
new = edit(doc,dict(area,text='HI',size=info['size'],width=info['width'],selection=info['selection']))
out = pdf.open(stream=new,filetype='pdf')
assert 'HI' in out[0].get_text()
assert len(out[0].get_cdrawings())==1
assert b'W n' in out[0].read_contents() and b'40 1600 m 300 1600 l S' in out[0].read_contents()
assert b'8 10 re f*' not in out[0].read_contents()
assert len(out[0].get_image_info())==0
# Keep binary pixels and any other page using a shared stream unchanged.
pixels = b'2 2 m 3 3 l S '
image_stream = b'q BI /BPC 8 /CS /G /W 14 /H 1 ID\n'+pixels+b'\nEI Q\n'
assert not any(op==b'line' for op,_,_,_ in operators(image_stream,paths=True))
doc = content_doc(drawing_stream)
doc.new_page(width=1440,height=1800)
doc[1].set_contents(doc[0].get_contents()[0])
group = dict(area,mode='Linework')
info = edit(doc,group)
result = edit(doc,dict(group,selection=info['selection'],apply=True,delta=[40,0]))
out = pdf.open(stream=result,filetype='pdf')
assert out[1].read_contents()==drawing_stream and out[0].read_contents()!=drawing_stream
assert out[0].get_cdrawings()[1]['rect'][0]==100
print('Linework, guarded selection, outlines, crossing paths, clips, inline images and shared page streams passed')

