import Cocoa
import PDFKit

struct TextStyle: Codable {
    var face: String?
    var color: Int = 0
    var alignment = 0
    var leading = 1.22
    static func ink(_ rgb:Int) -> NSColor {
        NSColor(srgbRed:CGFloat(rgb >> 16 & 255)/255,green:CGFloat(rgb >> 8 & 255)/255,blue:CGFloat(rgb & 255)/255,alpha:1)
    }
    func apply(to q:inout [String:Any]) throws {
        q["color"] = color
        q["alignment"] = alignment
        q["leading"] = leading
        if let face = face {
            guard let font = NSFont(name:face,size:14),
                  let url = CTFontCopyAttribute(font,kCTFontURLAttribute) as? URL else {
                throw Problem(message:"Choose an installed font to continue.")
            }
            q["face"] = face
            q["fontPath"] = url.path
        }
    }
}

final class Inspector:NSObject,NSTextFieldDelegate {
    weak var space:Workspace?
    var canvas:Canvas? {space?.owner?.view}
    let panel = Glass(19,panel:true)
    let scroll = NSScrollView()
    let host = TopView()
    let heading = caption("Text",19,bold:true)
    let details = NSTextField(wrappingLabelWithString:"")
    let fontLabel = caption("Font",13)
    let colorLabel = caption("Color",13)
    let alignLabel = caption("Alignment",13)
    let lineLabel = caption("Line Spacing",13)
    let family = NSPopUpButton()
    let face = NSPopUpButton()
    let color = NSPopUpButton()
    let size = NSTextField()
    let line = NSTextField()
    let sizeStep = NSStepper()
    let lineStep = NSStepper()
    let align = NSSegmentedControl()
    let separators = (0..<4).map{_ in NSBox()}
    var colors:[(String,Int)] = []
    var syncing = false
    var content:[NSView] = []
    var apply = NSButton(), cancel = NSButton(), replace = NSButton(), delete = NSButton()
    var kind = "Info"
    let families = ["Helvetica Neue","Helvetica","Arial","Arial Narrow","Avenir Next","Courier New","Georgia","Menlo","Palatino","Times New Roman","Trebuchet MS","Verdana"]
    var faces:[String] = []
    let hint = NSTextField(wrappingLabelWithString:"")

    func setup(_ space:Workspace) {
        self.space = space
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = host
        panel.body.addSubview(scroll)
        let primary = ToolButton("Apply",label:true) { [weak self] in self?.applyNow() }
        primary.strong = true
        primary.chosen = true
        apply = primary
        cancel = NSButton(title:"Cancel",target:self,action:#selector(cancelNow))
        replace = NSButton(title:"Replace Image…",target:self,action:#selector(chooseReplacement))
        delete = NSButton(title:"Delete Image",target:self,action:#selector(deleteImage))
        delete.hasDestructiveAction = true
        align.segmentCount = 4
        align.selectedSegmentBezelColor = cobalt
        align.trackingMode = .selectOne
        for (i,s) in ["left","center","right","justify"].enumerated() {
            align.setImage(glyph("text.align"+(s == "justify" ? "left" : s),15),forSegment:i)
            if i == 3 {align.setImage(glyph("text.justify",15),forSegment:i)}
            align.setToolTip(s.capitalized,forSegment:i)
        }
        for s in separators { s.boxType = .separator }
        for field in [size,line] {
            field.bezelStyle = .roundedBezel
            field.alignment = .center
            field.delegate = self
            field.font = .monospacedDigitSystemFont(ofSize:13,weight:.regular)
        }
        for (control,title) in [(family,"Font family"),(face,"Typeface"),(size,"Size in points"),(sizeStep,"Adjust size"),(line,"Line spacing"),(lineStep,"Adjust line spacing"),(align,"Alignment"),(color,"Color")] as [(NSControl,String)] {
            control.setAccessibilityLabel(title)
            control.target = self
            control.action = #selector(update(_:))
        }
        for step in [sizeStep,lineStep] {step.valueWraps = false; step.autorepeat = true}
        lineStep.increment = 0.1
        lineStep.minValue = 1
        lineStep.maxValue = 4
        details.font = .systemFont(ofSize:14)
        details.maximumNumberOfLines = 0
        details.lineBreakMode = .byWordWrapping
        hint.font = .systemFont(ofSize:12)
        hint.textColor = .secondaryLabelColor
        let controls:[NSView] = [heading,details,fontLabel,colorLabel,alignLabel,lineLabel,family,face,color,size,line,sizeStep,lineStep,align,apply,cancel,replace,delete,hint]
        content = controls + separators
        if let fallback = canvas?.fallback {
            content.append(fallback)
            fallback.target = self
            fallback.action = #selector(update(_:))
        }
        for v in content { host.addSubview(v) }
    }
    func loadFaces(_ name:String?) {
        face.removeAllItems()
        faces.removeAll()
        let familyName = family.titleOfSelectedItem ?? ""
        let members = NSFontManager.shared.availableMembers(ofFontFamily:familyName) ?? []
        for a in members {
            guard let ps = a[0] as? String,let label = a[1] as? String,let f = NSFont(name:ps,size:14),
                let url = CTFontCopyAttribute(f,kCTFontURLAttribute) as? URL,
                ["ttf","otf","ttc"].contains(url.pathExtension.lowercased()) else {continue}
            faces.append(ps)
            face.addItem(withTitle:label)
        }
        if let name = name,let idx = faces.firstIndex(of:name) {
            face.selectItem(at:idx)
        } else if let name = name {
            faces.insert(name,at:0)
            face.insertItem(withTitle:"Original",at:0)
            face.selectItem(at:0)
        } else if let idx = face.itemTitles.firstIndex(where:{["Regular","Book","Roman"].contains($0)}) {
            face.selectItem(at:idx)
        }
    }
    func loadColors(_ current:Int) {
        colors = [("Black",0),("Graphite",0x44464c),("White",0xffffff),("Blue",0x1056ff),("Navy",0x153362),("Teal",0x007977),("Green",0x208243),("Yellow",0xffdb29),("Orange",0xf38516),("Coral",0xf74b35),("Red",0xcc1b26),("Purple",0x792ec3)]
        if !colors.contains(where:{$0.1 == current}) {colors.insert((String(format:"#%06X",current),current),at:0)}
        color.removeAllItems()
        for (name,rgb) in colors {
            color.addItem(withTitle:name)
            color.lastItem?.image = NSImage(size:NSSize(width:18,height:18),flipped:false) { _ in
                let p = NSBezierPath(roundedRect:CGRect(x:1,y:1,width:16,height:16),xRadius:4,yRadius:4)
                TextStyle.ink(rgb).setFill();p.fill()
                NSColor.separatorColor.setStroke();p.stroke()
                return true
            }
        }
        color.selectItem(at:colors.firstIndex(where:{$0.1 == current}) ?? 0)
    }
    func sync() {
        guard let d = space?.owner,let v = canvas, let root = space else {return}
        syncing = true
        defer {syncing = false}
        kind = "Info"
        if root.mode == .edit {
            if v.editor != nil {kind = "Text"}
            else if v.vector != nil && v.pageRef != nil {kind = v.mode}
            else if v.pageRef != nil {kind = "Image"}
            else if ["Pen","Highlight"].contains(v.mode) {kind = v.mode}
        }
        heading.stringValue = kind == "Info" ? "Document" : kind
        apply.title = kind == "Outlined Text" ? "Type Replacement" : "Apply"
        delete.title = kind == "Linework" ? "Delete Selection" : "Delete Image"
        colorLabel.stringValue = "Color"
        sizeStep.increment = kind == "Linework" ? 0.1 : 1
        sizeStep.minValue = kind == "Linework" ? 0 : 1
        sizeStep.maxValue = kind == "Image" ? 10000 : (kind == "Pen" ? 30 : 300)
        switch kind {
        case "Linework","Outlined Text":
            let count = v.info["count"] as? Int ?? 0
            let selected = count == 1 ? "1 path selected." : "\(count) paths selected."
            if kind == "Linework" {
                colorLabel.stringValue = "Change Color"
                loadColors(v.query["ink"] as? Int ?? 0)
                color.insertItem(withTitle:"Original",at:0)
                if v.query["ink"] == nil {color.selectItem(at:0)}
                fontLabel.stringValue = "Stroke (pt)"
                sizeStep.maxValue = 100
                let weight = (v.query["weight"] ?? v.info["strokeWidth"]) as? Double ?? 1
                sizeStep.doubleValue = weight
                size.stringValue = count>1 && v.query["weight"] == nil ? "Mixed" : number(weight)
                hint.stringValue = selected+" Drag to move. Drag either handle on a single straight line to adjust its endpoints."
            } else {
                hint.stringValue = selected+" Check the highlighted paths. Typing a replacement removes these outlines on Apply. Choose the font in the text inspector."
            }
        case "Text":
            let name = v.style.face ?? v.info["font"] as? String ?? "Helvetica"
            let title = NSFont(name:name,size:14)?.familyName ?? name
            family.removeAllItems()
            family.addItems(withTitles:families.contains(title) ? families : [title]+families)
            family.selectItem(withTitle:title)
            loadFaces(name)
            loadColors(v.style.color)
            align.selectedSegment = v.style.alignment
            line.stringValue = number(v.style.leading)
            lineStep.doubleValue = v.style.leading
            updateSize()
        case "Image":
            fontLabel.stringValue = "Width (pt)"
            updateSize()
        case "Pen","Highlight":
            loadColors(kind == "Pen" ? v.penColor : v.markerColor)
            fontLabel.stringValue = "Stroke (pt)"
            size.doubleValue = v.penWidth
            sizeStep.doubleValue = v.penWidth
            hint.stringValue = kind == "Pen" ? "Drag on a page to draw. Use ⌘Z to undo a stroke." : "Drag across selectable text to mark it."
        default:
            let page = root.mode == .organize ? (root.grid.selection.min() ?? 0) : root.current
            let b = d.pdf.page(at:page)?.bounds(for:.cropBox) ?? .zero
            details.stringValue = "\(d.displayName ?? "Untitled")\n\n\(d.pdf.pageCount) page\(d.pdf.pageCount == 1 ? "" : "s")\n\nPage \(page+1)\n\(Int(b.width)) × \(Int(b.height)) pt\n\nPDF \(d.pdf.majorVersion).\(d.pdf.minorVersion)"
            if root.mode == .edit {
                switch v.mode {
                case "Linework": details.stringValue += "\n\nClick a path or drag around a group. Select a single straight line to move its endpoints."
                case "Outlined Text": details.stringValue += "\n\nDrag around one horizontal label. Inspect the highlighted paths before typing replacement text."
                default: details.stringValue += "\n\nClick text or an image to edit it. Click an empty area to add one."
                }
            }
        }
        if kind == "Text" {
            fontLabel.stringValue = "Font"
            if v.info["originalShow"] as? Bool == true {
                hint.stringValue = "Original PDF lettering. Keep the same character count and formatting to retain the original positions."
            } else if v.info["outlineReplacement"] as? Bool == true {
                hint.stringValue = "Outlined type has no font data. Choose a face and adjust the size to fit."
            } else if v.info["sheet"] as? Bool == true {
                hint.stringValue = "Estimated spacing. Check the edited label at high zoom before saving."
            } else {hint.stringValue = ""}
        }
        arrange(width:panel.bounds.width,height:panel.bounds.height)
    }
    func number(_ value:Double) -> String {String(format:"%.2f",value).replacingOccurrences(of:"\\.?0+$",with:"",options:.regularExpression)}
    func updateSize() {
        guard let v = canvas else {return}
        let val = kind == "Image" ? v.rect.width : v.size
        size.stringValue = number(val)+" pt"
        sizeStep.doubleValue = val
    }
    func arrange(width:CGFloat,height:CGFloat) {
        guard width > 0,height>0 else {return}
        let w = width-40
        scroll.frame = CGRect(x:0,y:0,width:width,height:height)
        for v in content {v.isHidden = true}
        func place(_ v:NSView,_ y:CGFloat,_ h:CGFloat = 28,_ x:CGFloat = 0,_ span:CGFloat? = nil) {
            v.isHidden = false
            v.frame = CGRect(x:20+x,y:y,width:span ?? w,height:h)
        }
        place(heading,22,26)
        func value(_ field:NSTextField,_ step:NSStepper,_ y:CGFloat) {
            place(field,y,26,w-85,61)
            place(step,y,26,w-22,20)
        }
        var bottom:CGFloat = 430
        switch kind {
        case "Outlined Text":
            place(hint,63,124)
            place(apply,202,34)
            place(cancel,246,32)
            bottom = 300
        case "Linework":
            place(colorLabel,73,20)
            place(color,100)
            if canvas?.info["stroked"] as? Bool == true {place(fontLabel,152,20,0,w-90);value(size,sizeStep,149)}
            place(hint,192,90)
            place(apply,296,34,0,(w-8)/2)
            place(cancel,296,34,(w+8)/2,(w-8)/2)
            place(delete,345,32)
            bottom = 402
        case "Text":
            place(separators[0],61,1)
            place(fontLabel,76,20)
            place(family,102,30)
            place(face,143,28,0,w-89)
            value(size,sizeStep,143)
            place(separators[1],188,1)
            place(colorLabel,202,20)
            place(color,228,30)
            place(separators[2],274,1)
            place(alignLabel,288,20)
            place(align,315,30)
            for i in 0..<4 {align.setWidth((w-10)/4,forSegment:i)}
            place(separators[3],362,1)
            place(lineLabel,385,20,0,w-87)
            value(line,lineStep,382)
            place(apply,435,34,0,(w-8)/2)
            place(cancel,435,34,(w+8)/2,(w-8)/2)
            if let v = canvas, v.query["mode"] as? String != "Add Text" {place(v.fallback,488,22)}
            bottom = 536
            if !hint.stringValue.isEmpty {
                place(hint,516,83)
                bottom = 614
            }
        case "Image":
            place(fontLabel,78,20,0,w-90)
            value(size,sizeStep,75)
            place(apply,123,32,0,(w-8)/2)
            place(cancel,123,32,(w+8)/2,(w-8)/2)
            place(separators[0],176,1)
            place(replace,196,32)
            place(delete,238,32)
            bottom = 290
        case "Pen","Highlight":
            place(colorLabel,73,20)
            place(color,100)
            if kind == "Pen" {place(fontLabel,152,20,0,w-90);value(size,sizeStep,149)}
            place(hint,197,70)
            bottom = 280
        default:
            place(details,66,350)
        }
        host.frame = CGRect(x:0,y:0,width:width,height:max(bottom,height))
    }
    func controlTextDidEndEditing(_ obj:Notification) {
        if let field = obj.object as? NSTextField {update(field)}
    }
    @objc func update(_ sender:NSControl) {
        guard !syncing,let v = canvas else {return}
        if sender === sizeStep {size.doubleValue = sizeStep.doubleValue}
        if sender === lineStep {line.stringValue = number(lineStep.doubleValue)}
        let val = min(sizeStep.maxValue,max(sizeStep.minValue,size.doubleValue))
        sizeStep.doubleValue = val
        if sender === size || sender === sizeStep {size.stringValue = number(val)+" pt"}
        if kind == "Linework" {
            if sender === color {
                let index = color.indexOfSelectedItem - 1
                if colors.indices.contains(index) {v.query["ink"] = colors[index].1}
                else {v.query.removeValue(forKey:"ink")}
            } else if sender === size || sender === sizeStep {
                v.query["weight"] = val
            } else {return}
        } else if kind == "Image" {
            guard v.rect.width>0 else {return}
            v.rect.size.height *= val/v.rect.width
            v.rect.size.width = val
        } else if kind == "Text" {
            if sender === family {loadFaces(nil)}
            if sender === family || sender === face {
                let i = face.indexOfSelectedItem
                if faces.indices.contains(i) { v.style.face = faces[i] == v.info["font"] as? String ? nil : faces[i] }
            }
            if sender === size || sender === sizeStep {v.size = val}
            if sender === line || sender === lineStep {
                v.style.leading = max(1,min(4,line.doubleValue))
                line.stringValue = number(v.style.leading)
                lineStep.doubleValue = v.style.leading
            }
            if sender === color {v.style.color = colors[color.indexOfSelectedItem].1}
            if sender === align {v.style.alignment = max(0,align.selectedSegment)}
        } else if kind == "Pen" {
            v.penWidth = val
            v.penColor = colors[color.indexOfSelectedItem].1
            return
        } else if kind == "Highlight" {v.markerColor = colors[color.indexOfSelectedItem].1;return}
        else {return}
        v.dirty = true
        v.layoutBox()
        v.owner?.checkpoint()
    }
    @objc func applyNow() {
        panel.window?.makeFirstResponder(nil)
        if canvas?.vector != nil {canvas?.applyPaths()} else {canvas?.commit()}
    }
    @objc func cancelNow() {canvas?.cancelEdit()}
    @objc func chooseReplacement() {canvas?.replaceImage()}
    @objc func deleteImage() {if kind=="Linework" {canvas?.removePaths()} else {canvas?.deleteImage()}}
}
