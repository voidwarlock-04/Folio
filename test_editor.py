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
