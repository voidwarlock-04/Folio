import Cocoa
import PDFKit

/// The window tests only touch synthetic pages and never send a share item.
enum GlassTests {
    static func run(_ d:Document) throws {
        let ui = d.space!, v = d.view, w = ui.window!
        w.makeKeyAndOrderFront(nil)
        func settle() {
            ui.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        }
        func mouse(_ type:NSEvent.EventType,_ source:NSView,_ pt:CGPoint,_ flags:NSEvent.ModifierFlags = []) {
            let p = source.convert(pt,to:nil)
            w.sendEvent(NSEvent.mouseEvent(with:type,location:p,modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!)
        }
        func point(_ x:CGFloat,_ y:CGFloat) -> CGPoint {
            let p = d.pdf.page(at:0)!
            return v.convert(CGPoint(x:x,y:p.bounds(for:.cropBox).height-y),from:p)
        }
        func click(_ button:ToolButton) {
            precondition(button.isEnabled && !button.isHiddenOrHasHiddenAncestor)
            button.press()
            settle()
        }
        let fresh = PDFDocument()
        for i in 0..<8 {
            let page = blank()
            label("Sheet \(i+1)",on:page,at:CGPoint(x:80,y:720))
            fresh.insert(page,at:i)
        }
        d.pdf = PDFDocument(data:fresh.dataRepresentation()!)!
        d.refresh(0)
        settle()
        let start = v.scaleFactor
        click(ui.zoomButtons[2])
        precondition(v.scaleFactor>start)
        click(ui.zoomButtons[0])
        click(ui.zoomButtons[3])
        precondition(abs(v.scaleFactor-start)<0.02)
        ui.toggleSidebar();settle()
        precondition(ui.sidebar.isHidden)
        ui.toggleSidebar();settle()
        ui.toggleInfo();settle()
        precondition(!ui.inspector.panel.isHidden)
        ui.toggleInfo();settle()
        click(ui.modeSwitch.buttons[2])
        let grid = ui.grid
        precondition(!ui.gridScroll.isHidden && grid.columns==4)
        func middle(_ i:Int)->CGPoint { CGPoint(x:grid.cell(i).midX,y:grid.cell(i).midY) }
        for i in [1,2] {
            mouse(.leftMouseDown,grid,middle(i),i==2 ? .command : [])
            mouse(.leftMouseUp,grid,middle(i),i==2 ? .command : [])
        }
        precondition(grid.selection==[1,2])
        let subset = ui.extracted()
        precondition(subset.pageCount==2 && subset.page(at:0)!.annotations.first?.contents=="Sheet 2")
        click(ui.organizeButtons[1])
        precondition(d.pdf.page(at:1)?.rotation==90 && d.pdf.page(at:2)?.rotation==90)
        mouse(.leftMouseDown,grid,middle(1))
        let edge = CGPoint(x:grid.cell(3).maxX-12,y:grid.cell(3).midY)
        mouse(.leftMouseDragged,grid,edge)
        mouse(.leftMouseUp,grid,edge)
        settle()
        precondition(grid.selection==[2,3] && d.pdf.page(at:2)?.annotations.first?.contents=="Sheet 2")
        click(ui.organizeButtons[3])
        precondition(d.pdf.pageCount==6)
        d.undoManager?.undo()
        settle()
        precondition(d.pdf.pageCount==8)
        ui.insertItem(NSMenuItem(title:"Blank Page",action:nil,keyEquivalent:""))
        settle()
        precondition(d.pdf.pageCount==9 && grid.selection.count==1)
        grid.selectAll(nil)
        precondition(!ui.organizeButtons[3].isEnabled)
        print("Grid selection, extraction, rotation, drag, delete, undo and insertion passed")
        grid.choose(0)
        click(ui.modeSwitch.buttons[0])
        click(ui.modeSwitch.buttons[1])
        click(ui.editButtons[2])
        let page = d.pdf.page(at:0)!
        let count = page.annotations.count
        mouse(.leftMouseDown,v,point(120,320))
        mouse(.leftMouseDragged,v,point(150,365))
        mouse(.leftMouseUp,v,point(170,355))
        precondition(page.annotations.count == count+1 && page.annotations.last?.type=="Ink")
        click(ui.editButtons[0])
        mouse(.leftMouseDown,v,point(100,190))
        mouse(.leftMouseUp,v,point(100,190))
        settle()
        let inspector = ui.inspector
        precondition(v.editor != nil && inspector.kind=="Text" && !inspector.panel.isHidden)
        let e = v.editor!
        e.insertText("In place",replacementRange:e.selectedRange())
        inspector.family.selectItem(withTitle:"Helvetica Neue")
        inspector.update(inspector.family)
        inspector.face.selectItem(withTitle:"Bold")
        inspector.update(inspector.face)
        inspector.size.stringValue = "20"
        inspector.update(inspector.size)
        inspector.color.selectItem(withTitle:"Blue")
        inspector.update(inspector.color)
        inspector.align.selectedSegment = 1
        inspector.update(inspector.align)
        inspector.line.stringValue = "1.5"
        inspector.update(inspector.line)
        precondition(v.pendingEdit?.format?.face=="HelveticaNeue-Bold" && v.style.color == 0x1056ff && v.size==20 && v.style.alignment==1 && v.style.leading==1.5)
        inspector.applyNow()
        settle()
        precondition(d.pdf.string?.contains("In place")==true && v.editor==nil)
        ui.toggleFind()
        d.search.stringValue = "In place"
        ui.find()
        settle()
        precondition(v.currentSelection?.string == "In place")
        ui.find(backwards:true)
        precondition(v.currentSelection?.string == "In place")
        ui.toggleFind()
        settle()
        ui.go(0)
        click(ui.editButtons[3])
        let target = d.pdf.findString("In place",withOptions:[]).first!
        let rect = target.bounds(for:d.pdf.page(at:0)!)
        let from = v.convert(CGPoint(x:rect.minX+1,y:rect.midY),from:d.pdf.page(at:0)!)
        let to = v.convert(CGPoint(x:rect.maxX-1,y:rect.midY),from:d.pdf.page(at:0)!)
        mouse(.leftMouseDown,v,from)
        mouse(.leftMouseDragged,v,to)
        mouse(.leftMouseUp,v,to)
        let saved = PDFDocument(data:d.pdf.dataRepresentation()!)!
        let kinds = saved.page(at:0)!.annotations.compactMap{$0.type}
        precondition(kinds.contains("Highlight") && kinds.contains("Ink"))
        click(ui.editButtons[0])
        mouse(.leftMouseDown,v,point(92,490))
        settle()
        precondition(v.editor != nil)
        v.editor?.insertText("Cancel me",replacementRange:NSRange(location:0,length:0))
        inspector.cancelNow()
        precondition(v.editor == nil && !(d.pdf.string ?? "").contains("Cancel me"))
        let file = LocalFiles.library.appendingPathComponent("bitmap.png")
        try LocalFiles.prepare(LocalFiles.library)
        let pixel = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:18,pixelsHigh:9,bitsPerSample:8,samplesPerPixel:3,hasAlpha:false,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        try pixel.representation(using:.png,properties:[:])!.write(to:file)
        click(ui.editButtons[1])
        try d.setImage(on:d.pdf.page(at:0)!,x:50,y:460,mode:"Add Image",url:file)
        settle()
        func selectImage() {
            mouse(.leftMouseDown,v,point(60,475))
            mouse(.leftMouseUp,v,point(60,475))
            settle()
            precondition(inspector.kind=="Image" && v.pageRef != nil)
        }
        selectImage()
        inspector.size.stringValue = "114"
        inspector.update(inspector.size)
        inspector.applyNow()
        settle()
        selectImage()
        precondition(abs(v.rect.width-114)<0.01)
        try d.setImage(on:d.pdf.page(at:0)!,x:60,y:475,mode:"Edit Image",url:file)
        settle()
        selectImage()
        inspector.deleteImage()
        settle()
        let meta = try engine(d.pdf.dataRepresentation()!,["page":0,"x":60,"y":475,"mode":"Edit Image","allowEmpty":true])
        let obj = try JSONSerialization.jsonObject(with:meta) as! [String:Any]
        precondition(obj["empty"] as? Bool == true)
        let share = try ui.shareURL(d)
        precondition(PDFDocument(url:share)?.pageCount==d.pdf.pageCount)
        ui.clearShare()
        precondition(!FileManager.default.fileExists(atPath:share.path))
        print("Image insert, width inspector, replacement, deletion and private share staging passed")
        click(ui.modeSwitch.buttons[0])
        d.undoManager?.removeAllActions()
        print("Inline creation, inspector, search, ink, highlight, cancellation and saved annotations passed")

        let sheet = NSMutableData()
        var media = CGRect(x:0,y:0,width:1500,height:2100)
        let context = CGContext(consumer:CGDataConsumer(data:sheet)!,mediaBox:&media,nil)!
        context.beginPDFPage(nil)
        context.translateBy(x:750,y:1050)
        context.rotate(by:.pi/2)
        context.textPosition = .zero
        let run = NSAttributedString(string:"AB-51",attributes:[.font:NSFont(name:"Helvetica",size:6)!])
        CTLineDraw(CTLineCreateWithAttributedString(run),context)
        context.endPDFPage()
        context.closePDF()
        let drawing = PDFDocument(data:sheet as Data)!
        drawing.page(at:0)!.rotation = 90
        d.pdf = drawing
        d.refresh(0)
        click(ui.modeSwitch.buttons[1])
        let mark = point(748,1044)
        mouse(.leftMouseDown,v,mark)
        mouse(.leftMouseUp,v,mark)
        settle()
        precondition(v.editor?.string == "AB-51" && v.scaleFactor > 2)
        let bounds = v.outline.bounds
        let corner = v.outline.convert(CGPoint(x:bounds.maxX-6,y:6),to:v.documentView)
        precondition(hypot(corner.x-v.points[3].x,corner.y-v.points[3].y)<0.2)
        v.editor?.selectAll(nil)
        v.editor?.insertText("AB-15",replacementRange:v.editor!.selectedRange())
        v.commit()
        settle()
        precondition(d.pdf.page(at:0)?.rotation == 90 && d.pdf.string?.contains("AB-15")==true)
        precondition(v.bounds.contains(point(748,1044)))
        click(ui.modeSwitch.buttons[0])
        d.undoManager?.removeAllActions()
        ui.fitPage()
        print("Rotated sheet selection, high-zoom frame alignment and inline save passed")

        let vectors = NSMutableData()
        media = CGRect(x:0,y:0,width:480,height:480)
        let drawingContext = CGContext(consumer:CGDataConsumer(data:vectors)!,mediaBox:&media,nil)!
        drawingContext.beginPDFPage(nil)
        drawingContext.setLineWidth(0.7)
        drawingContext.move(to:CGPoint(x:90,y:380))
        drawingContext.addLine(to:CGPoint(x:220,y:380))
        drawingContext.strokePath()
        let face = NSFont(name:"Helvetica",size:26)!
        var letters:[UniChar] = [65,66]
        var glyphs = [CGGlyph](repeating:0,count:2)
        precondition(CTFontGetGlyphsForCharacters(face,&letters,&glyphs,2))
        for (i,glyph) in glyphs.enumerated() {
            var shift = CGAffineTransform(translationX:120+CGFloat(i)*21,y:280)
            drawingContext.addPath(CTFontCreatePathForGlyph(face,glyph,&shift)!)
            drawingContext.fillPath()
        }
        drawingContext.endPDFPage()
        drawingContext.closePDF()
        d.pdf = PDFDocument(data:vectors as Data)!
        d.refresh(0)
        ui.fitPage()
        click(ui.modeSwitch.buttons[1])
        precondition(ui.editButtons[4].image != nil && ui.editButtons[5].image != nil)
        click(ui.editButtons[4])
        func gesture(_ a:CGPoint,_ b:CGPoint) {
            mouse(.leftMouseDown,v,a)
            if a != b {mouse(.leftMouseDragged,v,b)}
            mouse(.leftMouseUp,v,b)
            settle()
        }
        gesture(point(145,100),point(145,100))
        precondition(inspector.kind == "Linework" && v.vector?.overlay.handles.count == 2)
        gesture(point(220,100),point(235,128))
        precondition(v.dirty && v.pendingEdit?.path?.endpoints?.count == 4)
        inspector.color.selectItem(withTitle:"Blue")
        inspector.update(inspector.color)
        inspector.size.stringValue = "1.5"
        inspector.update(inspector.size)
        let pending = try PropertyListEncoder().encode(v.pendingEdit!)
        inspector.cancelNow()
        try v.restoreDraft(PropertyListDecoder().decode(PendingEdit.self,from:pending))
        inspector.applyNow()
        settle()
        precondition(v.vector == nil && !v.dirty)
        gesture(point(235,128),point(235,128))
        precondition(abs((v.info["strokeWidth"] as! Double)-1.5)<0.01)
        inspector.deleteImage()
        settle()
        precondition(v.pageRef == nil)
        d.undoManager?.undo()
        settle()
        gesture(point(235,128),point(235,128))
        precondition(v.vector != nil && v.info["straight"] as? Bool == true)
        inspector.cancelNow()
        click(ui.editButtons[5])
        gesture(point(114,173),point(171,209))
        precondition(inspector.kind == "Outlined Text" && v.info["count"] as? Int == 2)
        inspector.applyNow()
        precondition(v.editor != nil && inspector.kind=="Text")
        v.editor!.insertText("HI",replacementRange:NSRange(location:0,length:0))
        let typed = try PropertyListEncoder().encode(v.pendingEdit!)
        inspector.cancelNow()
        try v.restoreDraft(PropertyListDecoder().decode(PendingEdit.self,from:typed))
        inspector.applyNow()
        settle()
        precondition(d.pdf.string?.contains("HI")==true)
        d.undoManager?.undo()
        settle()
        precondition(d.pdf.string?.contains("HI") != true)
        click(ui.modeSwitch.buttons[0])
        d.undoManager?.removeAllActions()
        ui.fitPage()
        print("Vector selection, endpoint drag, style, delete, undo, outlined glyph replacement and draft restore passed")
    }
}
