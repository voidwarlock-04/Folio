import AppKit
import PDFKit

// Only the local recovery journal stores these coordinates. Never include
// paths or selection data in diagnostics.
struct PathDraft: Codable {
    var area: [Double]?
    var tolerance: Double?
    var selection: String?
    var delta: [Double]?
    var endpoints: [Double]?
    var weight: Double?
    var ink: Int?

    init(_ q:[String:Any]) {
        area = q["area"] as? [Double]
        tolerance = q["tolerance"] as? Double
        selection = q["selection"] as? String
        delta = q["delta"] as? [Double]
        endpoints = q["endpoints"] as? [Double]
        weight = q["weight"] as? Double
        ink = q["ink"] as? Int
    }
    func restore(_ q:inout [String:Any]) {
        q["area"] = area
        q["tolerance"] = tolerance
        q["selection"] = selection
        q["delta"] = delta
        q["endpoints"] = endpoints
        q["weight"] = weight
        q["ink"] = ink
    }
}

final class PathOverlay: NSView {
    var path = NSBezierPath()
    var handles: [CGPoint] = []
    var unit: CGFloat = 1
    var marquee = true
    var shade: NSColor = .controlAccentColor
    var weight: CGFloat = 1.6
    override func hitTest(_ point: NSPoint) -> NSView? {nil}
    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor.controlAccentColor
        if marquee {
            accent.withAlphaComponent(0.1).setFill()
            path.fill()
            path.setLineDash([4*unit,3*unit],count:2,phase:0)
        }
        path.lineWidth = weight*unit
        shade.setStroke()
        path.stroke()
        for pt in handles {
            let dot = NSBezierPath(ovalIn:CGRect(x:pt.x-5*unit,y:pt.y-5*unit,width:10*unit,height:10*unit))
            NSColor.white.setFill()
            dot.fill()
            accent.setStroke()
            dot.lineWidth = 2*unit
            dot.stroke()
        }
    }
}

final class PathGesture {
    let page: PDFPage
    var start: CGPoint
    var end: CGPoint
    var handle: Int?
    var initial: [Double] = []
    var selecting = true
    var moving = false
    let overlay = PathOverlay()
    init(_ page:PDFPage, _ start:CGPoint) {
        self.page = page
        self.start = start
        end = start
    }
}

extension Canvas {
    var vectorMode: Bool { mode == "Linework" || mode == "Outlined Text" }

    func vectorDown(_ pos:CGPoint) {
        guard let page = page(for:pos,nearest:false) else {return}
        let raw = location(pos,page)
        if let gesture = vector, page === pageRef, mode == "Linework" {
            let overlay = gesture.overlay
            let point = overlay.convert(pos,from:self)
            let handle = overlay.handles.firstIndex {hypot($0.x-point.x,$0.y-point.y)<9*overlay.unit}
            let local = overlay.path.bounds.insetBy(dx:-5*overlay.unit,dy:-5*overlay.unit)
            if handle != nil || local.contains(point) {
                gesture.start = raw
                gesture.handle = handle
                gesture.initial = (query["endpoints"] as? [Double]) ?? (query["delta"] as? [Double]) ?? [0,0]
                gesture.moving = true
                return
            }
        }
        if dirty {commit();return}
        if vector != nil {cancelEdit()}
        clearSelection()
        window?.makeFirstResponder(self)
        vector = PathGesture(page,raw)
        layoutVectors()
    }

    func vectorDrag(_ pos:CGPoint) {
        guard let g = vector else {return}
        let raw = location(pos,g.page)
        g.end = raw
        if g.moving {
            let dx = Double(raw.x-g.start.x), dy = Double(raw.y-g.start.y)
            var values = g.initial
            if values.count == 4 {
                for i in 0..<2 where g.handle == nil || g.handle == i {
                    values[i*2] += dx
                    values[i*2+1] += dy
                }
                query["endpoints"] = values
            } else {
                query["delta"] = [values[0]+dx,values[1]+dy]
            }
            dirty = true
        }
        layoutVectors()
    }

    func vectorUp(_ pos:CGPoint) {
        guard let g = vector else {return}
        if g.moving {
            if dirty {vectorDrag(pos);owner?.checkpoint()}
            g.moving = false
            return
        }
        guard g.selecting, let doc = document, g.page.document === doc, let bytes = doc.dataRepresentation() else {return}
        let a = g.start, b = location(pos,g.page)
        query = ["mode":mode,"page":doc.index(for:g.page),"x":a.x,"y":a.y,"tolerance":Double(4/scaleFactor)]
        if abs(a.x-b.x)*scaleFactor>3 && abs(a.y-b.y)*scaleFactor>3 {
            query["area"] = [Double(min(a.x,b.x)),Double(min(a.y,b.y)),Double(max(a.x,b.x)),Double(max(a.y,b.y))]
        }
        do {
            let result = try engine(bytes,query)
            guard let obj = try JSONSerialization.jsonObject(with:result) as? [String:Any],
                  let r = obj["rect"] as? [Double],r.count==4,let signature = obj["selection"] as? String else {
                throw Problem(message:"Could not read the selected paths.")
            }
            info = obj
            query["selection"] = signature
            pageRef = g.page
            rect = CGRect(x:r[0],y:r[1],width:max(0.001,r[2]-r[0]),height:max(0.001,r[3]-r[1]))
            presentVectors()
        } catch {
            cancelEdit()
            if LocalFiles.testing {preconditionFailure("Selection failed "+error.localizedDescription)}
            if let w = window {NSAlert(error:error).beginSheetModal(for:w)}
        }
    }

    func presentVectors() {
        guard let page = pageRef else {return}
        if vector == nil {vector = PathGesture(page,.zero)}
        vector?.selecting = false
        if info["straight"] as? Bool == true,query["endpoints"] == nil,
           let paths = info["paths"] as? [[Any]] {
            query["endpoints"] = paths.flatMap{$0.dropFirst().compactMap{($0 as? NSNumber)?.doubleValue}}
        }
        let bar = NSStackView()
        strip = bar
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        bar.layer?.cornerRadius = 7
        bar.edgeInsets = NSEdgeInsets(top:4,left:6,bottom:4,right:6)
        bar.addArrangedSubview(status)
        if mode == "Linework" {bar.addArrangedSubview(NSButton(title:"Delete",target:self,action:#selector(removePaths)))}
        bar.addArrangedSubview(NSButton(title:"Cancel",target:self,action:#selector(cancelEdit)))
        bar.addArrangedSubview(NSButton(title:mode == "Linework" ? "Apply" : "Type Replacement",target:self,action:#selector(applyPaths)))
        addSubview(bar)
        owner?.space?.editingBegan()
        layoutVectors()
    }

    @objc func applyPaths() {
        guard vector != nil else {return}
        if mode == "Linework" {commit();return}
        vector?.overlay.removeFromSuperview()
        vector = nil
        strip?.removeFromSuperview()
        strip = nil
        presentBox()
    }
    @objc func removePaths() {
        guard vector != nil,mode == "Linework" else {return}
        query["delete"] = true
        let wasDirty = dirty
        dirty = true
        commit()
        if vector != nil {
            query.removeValue(forKey:"delete")
            dirty = wasDirty
        }
    }

    func layoutVectors() {
        guard let g = vector,let host = documentView,g.page.document === document else {return}
        let page = g.page, crop = page.bounds(for:.cropBox)
        let overlay = g.overlay
        if overlay.superview !== host {host.addSubview(overlay)}
        func local(_ x:CGFloat,_ y:CGFloat)->CGPoint {
            host.convert(convert(CGPoint(x:crop.minX+x,y:crop.maxY-y),from:page),from:self)
        }
        let zero = local(0,0), unit = local(1,0)
        overlay.unit = max(.leastNonzeroMagnitude,hypot(unit.x-zero.x,unit.y-zero.y)/scaleFactor)
        let path = NSBezierPath()
        overlay.marquee = g.selecting
        var handles = [CGPoint]()
        if g.selecting {
            let a = local(g.start.x,g.start.y), b = local(g.end.x,g.end.y)
            path.appendRect(CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(b.x-a.x),height:abs(b.y-a.y)))
        } else if let ends = query["endpoints"] as? [Double],ends.count == 4 {
            handles = [local(ends[0],ends[1]),local(ends[2],ends[3])]
            path.move(to:handles[0])
            path.line(to:handles[1])
        } else if let commands = info["paths"] as? [[Any]] {
            let delta = query["delta"] as? [Double] ?? [0,0]
            for cmd in commands {
                let points = cmd.dropFirst().compactMap{($0 as? NSNumber)?.doubleValue}
                func pt(_ index:Int) -> CGPoint {local(points[index]+delta[0],points[index+1]+delta[1])}
                switch cmd.first as? String {
                case "m": path.move(to:pt(0))
                case "l": path.line(to:pt(0))
                case "c": path.curve(to:pt(4),controlPoint1:pt(0),controlPoint2:pt(2))
                case "h": path.close()
                default: break
                }
            }
        }
        let ink = query["ink"] as? Int
        overlay.shade = ink.map{TextStyle.ink($0)} ?? .controlAccentColor
        overlay.weight = min(80,max(1.6,(query["weight"] as? Double ?? 0)*scaleFactor))
        let inset = max(8,overlay.weight)*overlay.unit
        overlay.frame = path.bounds.insetBy(dx:-inset,dy:-inset)
        path.transform(using:AffineTransform(translationByX:-overlay.frame.minX,byY:-overlay.frame.minY))
        overlay.path = path
        overlay.handles = handles.map{overlay.convert($0,from:host)}
        overlay.needsDisplay = true
        if let bar = strip {
            let count = info["count"] as? Int ?? 0
            status.stringValue = count==1 ? "1 path" : "\(count) paths"
            layoutStrip(bar)
        }
    }

    override func keyDown(with event:NSEvent) {
        if vector != nil {
            if event.keyCode==53 {cancelEdit();return}
            if mode=="Linework" && [51,117].contains(event.keyCode) {removePaths();return}
            if event.keyCode==36 {applyPaths();return}
        }
        super.keyDown(with:event)
    }
}

