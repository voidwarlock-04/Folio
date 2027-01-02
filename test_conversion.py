"""Local synthetic interchange fixtures. No private sample files in CI."""
import csv
import io
import zipfile
import xml.etree.ElementTree as ET
from docx import Document
from pptx import Presentation
import openpyxl
from PIL import Image
from conversion import convert,ConversionError,pdf


def new(data,ext):
    raw = convert(data,dict(format=ext,mode='Create PDF'))
    return pdf.open(stream=raw,filetype='pdf')


def export(doc,ext,**kwargs):
    return convert(doc.tobytes(),dict(format=ext,mode='Export PDF',**kwargs))


p = new('Málaga\nParis\nTokyo'.encode(),'txt')
assert 'Málaga' in p[0].get_text()
assert 'Paris' in export(p,'txt').decode()
assert 'Málaga' in ET.fromstring(export(p,'xml'))[0].text
assert b'\\u225?' in export(p,'rtf')
assert b'data:image/png;base64,' in export(p,'html')
assert 'Example' in new(b'<h1>Example</h1><script>throw 1</script>','html')[0].get_text()
d = new(b'Name,Count\nAlice,32\nBob,15\n','csv')
assert 'Alice' in d[0].get_text()
d.insert_pdf(p)
for kind in ('docx','xlsx','pptx'):
    data = export(d,kind)
    assert zipfile.is_zipfile(io.BytesIO(data))
    if kind=='docx':
        assert Document(io.BytesIO(data)).tables[0].cell(1,0).text=='Alice'
    elif kind=='xlsx':
        book = openpyxl.load_workbook(io.BytesIO(data))
        assert len(book.worksheets)==2
        assert book.active['A2'].value=='Alice' and book.active['B2'].value==32
    else:
        deck = Presentation(io.BytesIO(data))
        assert len(deck.slides)==2 and any(s.has_text_frame and 'Alice' in s.text for s in deck.slides[0].shapes)
    out = new(data,kind)
    assert 'Alice' in out[0].get_text()
    assert 'Paris' in ''.join(page.get_text() for page in out)
for kind in ('docx','pptx'):
    out = new(export(d,kind+'-layout',pages=[0]),kind)
    assert len(out)==1 and out[0].get_image_info()
assert list(csv.reader(io.StringIO(export(d,'csv',pages=[0]).decode('utf-8-sig'))))[1]==['Alice','32']
assert 'Alice' not in export(d,'txt',pages=[1]).decode()
for typ in ('jpg','png','tiff','bmp','webp','svg'):
    img = export(d,typ,pages=[1],dpi=72)
    assert len(new(img,typ))==1
    if typ!='svg':
        with Image.open(io.BytesIO(img)) as image:
            assert image.size==(595,842)
    else:
        assert ET.fromstring(img).tag.endswith('svg')
with zipfile.ZipFile(io.BytesIO(export(d,'png',pages=[1,0]))) as pack:
    assert pack.namelist()==['Page-0002.png','Page-0001.png']
scan = new(export(d,'png',pages=[0]),'png')
assert export(scan,'txt',ocr={'0':'Scanned text'})==b'Scanned text'
try:
    export(scan,'txt')
    raise AssertionError('Unexpected empty text export')
except ConversionError:
    pass
safe = new(b'Name,Count\n=1+1,0\n','csv')
cells = openpyxl.load_workbook(io.BytesIO(export(safe,'xlsx'))).active
assert cells['A2'].data_type=='s' and cells['A2'].value=='=1+1'
assert b"'=1+1" in export(safe,'csv')
print('Word, Excel, slides, CSV, image ZIP, SVG, page ranges, OCR handoff and text conversions passed')

