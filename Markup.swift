import Cocoa
import PDFKit

final class Stroke {
    let page: PDFPage
    var points: [CGPoint]
    let preview = CAShapeLayer()
    init(page:PDFPage,first:CGPoint) {
        self.page = page
        points = [first]
        preview.lineCap = .round
        preview.lineJoin = .round
        preview.fillColor = nil
    }
}

extension Canvas {
    func beginMarkup(at point:CGPoint, page:PDFPage) {
        clearSelection()
        let line = Stroke(page:page,first:convert(point,to:page))
        stroke = line
        if mode == "Pen" {
            wantsLayer = true
            line.preview.strokeColor = TextStyle.ink(penColor).cgColor
            line.preview.lineWidth = penWidth*scaleFactor
            line.preview.frame = bounds
            layer?.addSublayer(line.preview)
        }
    }
    func extendMarkup(to point:CGPoint) {
        guard let line = stroke else {return}
        let q = convert(point,to:line.page)
        guard line.page.bounds(for:.cropBox).contains(q) else {return}
        if mode == "Highlight" {
            setCurrentSelection(line.page.selection(from:line.points[0],to:q),animate:false)
        } else {
            line.points.append(q)
            let path = CGMutablePath()
            path.addLines(between:line.points.map{convert($0,from:line.page)})
            line.preview.path = path
        }
    }
    func endMarkup() {
        guard let line = stroke else {return}
        stroke = nil
        line.preview.removeFromSuperlayer()
        if mode == "Highlight" {
            if let s = currentSelection {highlight(s)}
            return
        }
        guard let d = owner,line.points.count > 1,d.snapshot() else {return}
        let polygon = CGMutablePath()
        polygon.addLines(between:line.points)
        let r = polygon.boundingBoxOfPath.insetBy(dx:-penWidth,dy:-penWidth)
        let path = NSBezierPath()
        for (i,p) in line.points.enumerated() {
            let pos = CGPoint(x:p.x-r.minX,y:p.y-r.minY)
            if i==0 {path.move(to:pos)} else {path.line(to:pos)}
        }
        let ink = PDFAnnotation(bounds:r,forType:.ink,withProperties:nil)
        ink.color = TextStyle.ink(penColor)
        let border = PDFBorder()
        border.lineWidth = penWidth
        ink.border = border
        ink.add(path)
        line.page.addAnnotation(ink)
        updateMarkup()
    }
    func highlight(_ selection:PDFSelection) {
        let lines = selection.selectionsByLine()
        guard !lines.isEmpty,owner?.snapshot() == true else {return}
        for line in lines {
            for page in line.pages {
                let mark = PDFAnnotation(bounds:line.bounds(for:page),forType:.highlight,withProperties:nil)
                mark.color = TextStyle.ink(markerColor).withAlphaComponent(0.55)
                page.addAnnotation(mark)
            }
        }
        clearSelection()
        updateMarkup()
    }
    func updateMarkup() {
        owner?.appliedChanges = true
        owner?.checkpoint(pdfChanged:true)
        owner?.space?.list.invalidate()
        owner?.space?.grid.invalidate()
        needsDisplay = true
    }
    func beginText(on page:PDFPage, point:CGPoint) {
        guard let doc = document else {return}
        let box = page.bounds(for:.cropBox)
        let angle = CGFloat(page.rotation)
        info = ["font":"Helvetica","text":"","size":14.0,"color":0,"leading":1.22,
                "angle":angle,"sheet":max(box.width,box.height)>=1200]
        let rotated = CGRect(origin:.zero,size:box.size).applying(CGAffineTransform(rotationAngle:angle * .pi/180))
        let hit = inFrame(point)
        let width = min(260,max(12,rotated.maxX-hit.x-8))
        let x = max(rotated.minX,min(hit.x,rotated.maxX-width))
        let y = max(rotated.minY,min(hit.y,rotated.maxY-24))
        let raw = onPage(CGPoint(x:x,y:y))
        query = ["mode":"Add Text","x":raw.x,"y":raw.y,"page":doc.index(for:page),"angle":angle]
        rect = CGRect(x:x,y:y,width:width,height:22)
        pageRef = page
        presentBox()
    }
    func deleteImage() {
        guard let d = owner,let page = pageRef,editor == nil,let bytes = document?.dataRepresentation() else {return}
        do {
            var q = query
            q["path"] = ""
            let result = try engine(bytes,q)
            guard let doc = PDFDocument(data:result),doc.pageCount == d.pdf.pageCount,d.snapshot() else {
                throw Problem(message:"Could not delete this image.")
            }
            let index = d.pdf.index(for:page)
            resetEdit()
            d.pdf = doc
            d.refresh(index)
        } catch {
            Diagnostics.shared.failure(.imageFailed,error)
            NSAlert(error:error).runModal()
        }
    }
}
