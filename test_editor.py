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
