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
