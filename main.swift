import Cocoa
import PDFKit

func blank() -> PDFPage {
    let page = PDFPage()
    page.setBounds(CGRect(x:0,y:0,width:612,height:792), for:.mediaBox)
    return page
}
func label(_ text:String, on page:PDFPage, at point:CGPoint) {
    let box = page.bounds(for:.cropBox)
    let width = min(270,box.width)
    let rect = CGRect(x:max(box.minX,min(point.x,box.maxX-width)),y:max(box.minY,min(point.y-32,box.maxY-32)),width:width,height:32)
    let a = PDFAnnotation(bounds:rect,forType:.freeText,withProperties:nil)
    a.contents = text
    a.font = .systemFont(ofSize:14)
    a.fontColor = .black
    a.color = .clear
    let border = PDFBorder()
    border.lineWidth = 0
    a.border = border
    page.addAnnotation(a)
}
func insert(_ source:PDFDocument, into doc:PDFDocument, at index:Int) {
    for i in 0..<source.pageCount {
        doc.insert(source.page(at:i)!.copy() as! PDFPage,at:index+i)
    }
}
@objc(FolioDocument) class Document:NSDocument {
    var pdf = PDFDocument()
    var recovery: RecoveryJournal?
    var appliedChanges = false
    var needsPDFSnapshot = false
    var recoveryWarning = false
    override var isDocumentEdited: Bool { view.dirty || super.isDocumentEdited }

    override func save(to url: URL, ofType typeName: String, for operation: NSDocument.SaveOperationType,
                       completionHandler: @escaping (Error?) -> Void) {
        super.save(to: url, ofType: typeName, for: operation) { error in
            if let error = error {
                Diagnostics.shared.failure(.saveFailed, error)
            } else if operation == .saveOperation || operation == .saveAsOperation {
                Diagnostics.shared.record(.saved)
                if !self.isDocumentEdited { self.clearRecovery() }
            }
            completionHandler(error)
        }
    }

    override func close() {
        clearRecovery()
        space?.clearShare()
        super.close()
    }

    let view = Canvas()
    weak var space: Workspace?
    let search = NSSearchField()
    override init() {
        super.init()
        pdf.insert(blank(),at:0)
    }
    override func read(from data:Data,ofType typeName:String) throws {
        guard let d = PDFDocument(data:data), d.pageCount>0 else {
            Diagnostics.shared.record(.invalidPDF)
            throw CocoaError(.fileReadCorruptFile)
        }
        guard !d.isEncrypted else {
            Diagnostics.shared.record(.encryptedPDF)
            throw Problem(message: "Folio cannot open encrypted PDFs.")
        }
        Diagnostics.shared.record(.opened)
        pdf = d
        view.document = d
    }
    override func data(ofType typeName:String) throws -> Data {
        if view.dirty {view.commit();if view.dirty {throw CocoaError(.userCancelled)}}
        guard let data = pdf.dataRepresentation() else {
            Diagnostics.shared.record(.serializationFailed)
            throw CocoaError(.fileWriteUnknown)
        }
        return data
    }
    override func canClose(withDelegate delegate:Any,shouldClose shouldCloseSelector:Selector?,contextInfo:UnsafeMutableRawPointer?) {
        if view.dirty {
            view.commit()
            if view.dirty {return}
        }
        super.canClose(withDelegate:delegate,shouldClose:shouldCloseSelector,contextInfo:contextInfo)
    }
    override func makeWindowControllers() {
        let w = NSWindow(contentRect:NSRect(x:0,y:0,width:1170,height:780),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        w.center()
        w.isReleasedWhenClosed = false
        w.contentMinSize = NSSize(width:360,height:220)
        addWindowController(NSWindowController(window:w))
        view.document = pdf
        view.displayMode = .singlePageContinuous
        let root = Workspace(frame:w.contentView!.bounds)
        w.contentView = root
        view.owner = self
        view.tools.addItems(withTitles:["Select","Edit Text","Edit Image","Add Image","Pen","Highlight","Add Text"])
        view.setup()
        search.target = self
        search.action = #selector(findNext)
        search.sendsWholeSearchString = true
        root.install(in:w,document:self)
        w.makeFirstResponder(view)
    }
    @objc func findNext() { space?.find() }
    @objc func findInFolio(_ sender:Any?) { if space?.finding == true {search.selectText(nil)} else {space?.toggleFind()} }
    @objc func nextInFolio(_ sender:Any?) {space?.find()}
    @objc func readMode(_ sender:Any?) {space?.switchMode(.read)}
    @objc func editMode(_ sender:Any?) {space?.switchMode(.edit)}
    @objc func organizeMode(_ sender:Any?) {space?.switchMode(.organize)}
    @objc func togglePanel(_ sender:Any?) {space?.toggleSidebar()}
    @objc func showInspector(_ sender:Any?) {space?.toggleInfo()}
    @objc func sharePDF(_ sender:Any?) {space?.share()}
    @objc func addType(_ sender:Any?) {space?.useTool("Add Text")}
    @objc func addPhoto(_ sender:Any?) {space?.useTool("Add Image")}
    @objc func plus(_ sender:Any?) {space?.magnify(1.2)}
    @objc func minus(_ sender:Any?) {space?.magnify(1/1.2)}
    @objc func fit(_ sender:Any?) {space?.fitPage()}
    func snapshot() -> Bool {
        guard let data = pdf.dataRepresentation() else {
            Diagnostics.shared.record(.serializationFailed)
            return false
        }
        let i = space?.mode == .organize ? (space?.grid.selection.min() ?? 0) : (space?.current ?? 0)
        undoManager?.registerUndo(withTarget:self) { target in
            guard target.snapshot(),let restored = PDFDocument(data:data) else {Diagnostics.shared.record(.undoFailed);return}
            target.pdf = restored
            target.refresh(i)
        }
        return true
    }
    func refresh(_ i:Int) {
        view.resetEdit()
        appliedChanges = true
        checkpoint(pdfChanged: true)
        let target = min(i,pdf.pageCount-1)
        if space?.mode != .organize {
            view.document = nil
            view.document = pdf
            view.go(to:pdf.page(at:target)!)
        }
        space?.reload(target)
    }
    func addBlank() {
        guard let page = view.currentPage,snapshot() else {return}
        let i = pdf.index(for:page)+1
        pdf.insert(blank(),at:i)
        refresh(i)
    }
    func rotateCurrent() {
        guard let p = view.currentPage,snapshot() else {return}
        p.rotation = (p.rotation+90)%360
        refresh(pdf.index(for:p))
    }
}
class Delegate:NSObject,NSApplicationDelegate {
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { Diagnostics.shared.record(.stopped) }
    func applicationDidFinishLaunching(_ notification:Notification) {
        Diagnostics.shared.record(.started)
        Document.offerRecovery()
        if NSDocumentController.shared.documents.isEmpty {NSDocumentController.shared.newDocument(nil)}
        NSApp.activate(ignoringOtherApps:true)
    }
}
if CommandLine.arguments.contains("--test") {
    let d = PDFDocument()
    d.insert(blank(),at:0)
    label("Sample",on:d.page(at:0)!,at:CGPoint(x:100,y:500))
    let other = PDFDocument(data:d.dataRepresentation()!)!
    insert(other,into:d,at:1)
    d.page(at:0)!.rotation = 90
    let first = d.page(at:0)!; d.removePage(at:0); d.insert(first,at:1)
    let result = PDFDocument(data:d.dataRepresentation()!)!
    precondition(result.pageCount == 2 && result.page(at:1)?.rotation == 90 && result.page(at:0)?.annotations.first?.contents == "Sample")
    print("PDF round trip passed",NSDocumentController.shared.defaultType ?? "missing type")
    exit(0)
}
let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
let menu = NSMenu()
for (title,commands) in [("Folio",["Quit Folio|terminate:|q"]),("File",["New|newDocument:|n","Open…|openDocument:|o","Close|performClose:|w","Save|saveDocument:|s","Save As…|saveDocumentAs:|S","Share…|sharePDF:|"]),("Edit",["Undo|undo:|z","Redo|redo:|Z","Cut|cut:|x","Copy|copy:|c","Paste|paste:|v","Select All|selectAll:|a","Find…|findInFolio:|f","Find Next|nextInFolio:|g","Add Text|addType:|","Add Image|addPhoto:|"]),("View",["Read|readMode:|1","Edit|editMode:|2","Organize|organizeMode:|3","Toggle Sidebar|togglePanel:|0","Toggle Inspector|showInspector:|i","Zoom In|plus:|=","Zoom Out|minus:|-","Fit Page|fit:|9"])] {
    let sub = NSMenu(title:title)
    menu.addItem(withTitle:title,action:nil,keyEquivalent:"").submenu = sub
    for command in commands {
        let parts = command.components(separatedBy:"|")
        sub.addItem(withTitle:parts[0],action:NSSelectorFromString(parts[1]),keyEquivalent:parts[2])
    }
}
app.mainMenu = menu
delegate.addHelp(to:menu)
if CommandLine.arguments.contains("--support-test") {
    try SupportTests.run()
    exit(0)
}
_ = NSDocumentController.shared
if CommandLine.arguments.contains("--window-test") {
    let sample = PDFDocument(); sample.insert(blank(),at:0)
    let png = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:8,pixelsHigh:8,bitsPerSample:8,samplesPerPixel:3,hasAlpha:false,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".png")
    try! png.representation(using:.png,properties:[:])!.write(to:url)
    let edited = try! engine(sample.dataRepresentation()!,["mode":"Add Image","page":0,"x":20,"y":30,"width":60,"path":url.path])
    try? FileManager.default.removeItem(at:url)
    precondition(PDFDocument(data:edited)?.pageCount == 1)
    let doc = try! NSDocumentController.shared.makeUntitledDocument(ofType:"com.adobe.pdf") as! Document
    doc.makeWindowControllers()
    doc.windowControllers.first!.window!.contentView!.layoutSubtreeIfNeeded()
    doc.addBlank()
    precondition(doc.pdf.pageCount == 2)
    let testWindow = doc.windowControllers.first!.window!
    let root = testWindow.contentView as! Workspace
    for width:CGFloat in [360,520,699,700,860,1170] {
        testWindow.setContentSize(NSSize(width:width,height:width==360 ? 220 : 780))
        root.layoutSubtreeIfNeeded()
        precondition(root.bounds.width==width && root.sidebar.isHidden == (width<700))
        precondition(doc.view.frame.width >= 320 && doc.view.frame.maxX<=width)
    }
    try GlassTests.run(doc)
    print("Window and page insertion passed")
    if let file = CommandLine.arguments.last,file.hasSuffix(".pdf") {
        let v = doc.view
        let w = doc.windowControllers.first!.window!
        w.orderFront(nil)
        doc.pdf = PDFDocument(url:URL(fileURLWithPath:file))!
        doc.refresh(0)
        w.contentView!.layoutSubtreeIfNeeded()
        root.switchMode(.edit)
        func click(_ name:String,_ x:CGFloat,_ y:CGFloat) {
            root.useTool(name)
            let page = doc.pdf.page(at:0)!
            let pt = v.convert(v.convert(CGPoint(x:x,y:page.bounds(for:.cropBox).height-y),from:page),to:nil)
            let event = NSEvent.mouseEvent(with:.leftMouseDown,location:pt,modifierFlags:[],timestamp:0,windowNumber:w.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
            w.sendEvent(event)
            precondition(v.pageRef != nil,"Click missed")
        }
        click("Edit Text",40,40)
        let e = v.editor!
        precondition(e.string.contains("original"))
        precondition(w.firstResponder === e)
        e.selectAll(nil)
        e.insertText("Edited in place with a native cursor and a new line.",replacementRange:e.selectedRange())
        func dragHandle(_ h:Int,_ dx:CGFloat,_ dy:CGFloat) {
            let point = v.outline.convert(v.outline.handles[h],to:nil)
            let end = CGPoint(x:point.x+dx*v.scaleFactor,y:point.y+dy*v.scaleFactor)
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseDragged,.leftMouseUp] {
                w.sendEvent(NSEvent.mouseEvent(with:type,location:type == .leftMouseDown ? point : end,modifierFlags:[],timestamp:0,windowNumber:w.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!)
            }
        }
        let original = v.rect.width
        dragHandle(5,-22,0)
        precondition(v.rect.width < original-20)
        precondition(v.dirty)
        v.commit()
        precondition(doc.pdf.string!.contains("Edited"))
        click("Edit Image",55,210)
        dragHandle(3,-40,20)
        precondition(abs(v.rect.width-160)<2)
        v.commit()
        precondition(v.pageRef == nil)
        doc.undoManager?.undo()
        precondition(doc.pdf.string!.contains("Edited"))
        click("Edit Image",55,210)
        precondition(abs(v.rect.width-200)<2)
        v.cancelEdit()
        doc.undoManager?.undo()
        precondition(!doc.pdf.string!.contains("Edited"))
        print("Inline editing and resize passed")
    }
    doc.clearRecovery()
    try? FileManager.default.removeItem(at: LocalFiles.library)
    exit(0)
}
app.run()

class InlineText: NSTextView {
    weak var canvas:Canvas?
    override func keyDown(with event:NSEvent) {
        if event.keyCode == 53 {canvas?.cancelEdit();return}
        if event.keyCode == 36 && event.modifierFlags.contains(.command) {canvas?.commit();return}
        super.keyDown(with:event)
    }
}
class FrameView:NSView {
    var handles:[CGPoint] = []
    override func draw(_ dirtyRect:NSRect) {
        NSColor.controlAccentColor.setStroke()
        NSBezierPath(rect:bounds.insetBy(dx:6,dy:6)).stroke()
        for pt in handles {
            let box = NSBezierPath(roundedRect:NSRect(x:pt.x-4,y:pt.y-4,width:8,height:8),xRadius:2,yRadius:2)
            NSColor.white.setFill()
            box.fill()
            box.stroke()
        }
    }
}
class Canvas:PDFView,NSTextViewDelegate {
    weak var owner:Document?
    let tools = NSPopUpButton()
    var pageRef:PDFPage?
    var query:[String:Any] = [:]
    var info:[String:Any] = [:]
    var rect = CGRect.zero, start = CGRect.zero
    let outline = FrameView()
    var preview:CGFont?
    var editor:InlineText?
    var strip:NSStackView?
    let fallback = NSButton(checkboxWithTitle:"Allow Helvetica",target:nil,action:nil)
    var size:CGFloat = 12, initialSize:CGFloat = 12
    var drag:Int?
    var style = TextStyle()
    var stroke:Stroke?
    var penWidth:CGFloat = 2
    var penColor = 0x1056ff
    var markerColor = 0xffdb29
    var dirty = false
    var points:[CGPoint] = []
    let status = NSTextField(labelWithString:"")
    var mode:String {tools.titleOfSelectedItem ?? "Select"}
    func setup() {
        tools.target = self
        tools.action = #selector(changeTool)
        tools.toolTip = "Edit Text or Edit Image • Click an object, then drag its handles"
        NotificationCenter.default.addObserver(self,selector:#selector(layoutBox),name:.PDFViewScaleChanged,object:self)
    }
    @objc func changeTool() {
        if dirty,let previous = query["mode"] as? String {
            let next = mode
            tools.selectItem(withTitle:previous)
            commit()
            if pageRef != nil {return}
            tools.selectItem(withTitle:next)
        }
        cancelEdit()
    }
    @objc func cancelEdit() {
        let wasDirty = dirty
        resetEdit()
        if wasDirty { owner?.cancelDraft() }
    }
    func resetEdit() {
        if editor != nil {window?.makeFirstResponder(self)}
        editor?.removeFromSuperview()
        preview = nil
        editor = nil
        strip?.removeFromSuperview()
        strip = nil
        outline.removeFromSuperview()
        pageRef = nil
        drag = nil
        dirty = false
        query = [:]
        info = [:]
        style = TextStyle()
        owner?.space?.editorEnded()
    }
    override func hitTest(_ point:NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard mode != "Select",let hit = hit else {return hit}
        if let bar = strip, hit === bar || hit.isDescendant(of:bar) {return hit}
        if hit is NSScroller {return hit}
        let pos = convert(point,from:superview)
        if handle(pos) != nil {return self}
        if let e = editor,e.bounds.contains(e.convert(pos,from:self)) {return e}
        return self
    }
    func handle(_ pos:CGPoint)->Int? {
        guard pageRef != nil else {return nil}
        let p = outline.convert(pos,from:self)
        return outline.handles.firstIndex {hypot($0.x-p.x,$0.y-p.y)<7}
    }
    func location(_ pos:CGPoint,_ page:PDFPage)->CGPoint {
        let p = convert(pos,to:page), b = page.bounds(for:.cropBox)
        return CGPoint(x:p.x-b.minX,y:b.maxY-p.y)
    }
    override func mouseDown(with event:NSEvent) {
        if mode == "Select" {super.mouseDown(with:event);return}
        let pos = convert(event.locationInWindow,from:nil)
        if let h = handle(pos) {
            drag = h
            start = rect
            initialSize = size
            return
        }
        if pageRef != nil {
            if dirty {commit();return}
            cancelEdit()
        }
        guard let page = page(for:pos,nearest:false) else {return}
        if mode == "Pen" || mode == "Highlight" {beginMarkup(at:pos,page:page);return}
        let pt = location(pos,page)
        if mode == "Add Text" {beginText(on:page,point:pt);return}
        guard let data = document?.dataRepresentation() else {return}
        if mode == "Add Image" {owner?.edit(page,pt.x,pt.y,mode);return}
        do {
            query = ["allowEmpty":true,"mode":mode,"x":pt.x,"y":pt.y,"page":document!.index(for:page)]
            let response = try engine(data,query)
            guard let obj = try JSONSerialization.jsonObject(with:response) as? [String:Any] else {return}
            if obj["empty"] as? Bool == true {
                if mode == "Edit Text" {beginText(on:page,point:pt)}
                else {owner?.edit(page,pt.x,pt.y,"Add Image")}
                return
            }
            guard let a = obj["rect"] as? [Double],a.count==4 else {return}
            info = obj
            rect = CGRect(x:a[0],y:a[1],width:a[2]-a[0],height:a[3]-a[1])
            pageRef = page
            presentBox()
            if let e = editor {
                let i = e.characterIndexForInsertion(at:e.convert(pos,from:self))
                e.setSelectedRange(NSRange(location:min(i,e.string.utf16.count),length:0))
            }
        } catch {
            Diagnostics.shared.failure(.inlineEditFailed, error)
            cancelEdit()
            NSSound.beep()
            toolTip = error.localizedDescription
        }
    }
    func presentBox() {
        guard let host = documentView else {return}
        host.addSubview(outline)
        let bar = NSStackView()
        strip = bar
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        bar.layer?.cornerRadius = 7
        bar.edgeInsets = NSEdgeInsets(top:5,left:10,bottom:5,right:10)
        bar.addArrangedSubview(status)
        style = TextStyle(color:info["color"] as? Int ?? 0,leading:info["leading"] as? Double ?? 1.22)
        fallback.state = .off
        if let value = info["text"] as? String {
            size = info["size"] as? Double ?? 14
            let e = InlineText(frame:rect)
            editor = e
            e.canvas = self
            e.isRichText = false
            e.isAutomaticQuoteSubstitutionEnabled = false
            e.isAutomaticDashSubstitutionEnabled = false
            e.isVerticallyResizable = false
            e.isHorizontallyResizable = false
            e.textContainer?.lineFragmentPadding = 0
            e.textContainer?.widthTracksTextView = true
            e.textContainer?.heightTracksTextView = false
            e.textContainer?.containerSize = NSSize(width:rect.width,height:100000)
            e.backgroundColor = .white
            if let b64 = info["embedded"] as? String,!b64.isEmpty,let bytes = Data(base64Encoded:b64),let provider = CGDataProvider(data:bytes as CFData) {
                preview = CGFont(provider)
            }
            let rgb = info["color"] as? Int ?? 0
            e.textColor = NSColor(srgbRed:CGFloat(rgb >> 16)/255,green:CGFloat((rgb >> 8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
            if rgb > 0xcccccc {e.backgroundColor = .darkGray}
            e.allowsUndo = true
            e.insertionPointColor = .systemBlue
            e.string = value.replacingOccurrences(of:"\u{a0}",with:" ")
            e.delegate = self
            outline.addSubview(e)

            let n = info["font"] as! String
            if let font = NSFont(name:n,size:size),font.fontName == n,
               let url = CTFontCopyAttribute(font,kCTFontURLAttribute) as? URL,["otf","ttf"].contains(url.pathExtension.lowercased()) {query["local"] = url.path}
        } else {
            bar.addArrangedSubview(NSButton(title:"Replace or Delete…",target:self,action:#selector(replaceImage)))
        }
        bar.addArrangedSubview(NSButton(title:"Cancel",target:self,action:#selector(cancelEdit)))
        bar.addArrangedSubview(NSButton(title:"Apply",target:self,action:#selector(commit)))
        addSubview(bar)
        owner?.space?.editingBegan()
        layoutBox()
        if let e = editor {window?.makeFirstResponder(e)}
    }
    @objc func replaceImage() {
        guard let page = pageRef else {return}
        guard let x = query["x"] as? CGFloat, let y = query["y"] as? CGFloat else {return}
        owner?.edit(page,x,y,"Edit Image")
    }
    func textDidChange(_ notification:Notification) {
        dirty = true
        layoutBox()
        owner?.checkpoint()
    }
    @objc func layoutBox() {
        guard let page = pageRef,let host = documentView,let bar = strip else {return}
        let crop = page.bounds(for:.cropBox)
        func local(_ x:CGFloat,_ y:CGFloat)->CGPoint {
            host.convert(convert(CGPoint(x:crop.minX+x,y:crop.maxY-y),from:page),from:self)
        }
        if let e = editor {
            let fontName = info["font"] as? String ?? "Helvetica"
            let font = style.face.flatMap{NSFont(name:$0,size:size*scaleFactor)} ?? preview.map { CTFontCreateWithGraphicsFont($0,size*scaleFactor,nil,nil) as NSFont } ?? NSFont(name:fontName,size:size*scaleFactor)
            let displayFont = font ?? NSFont.systemFont(ofSize:size*scaleFactor)
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = [NSTextAlignment.left,.center,.right,.justified][style.alignment]
            paragraph.minimumLineHeight = size*scaleFactor*style.leading
            paragraph.maximumLineHeight = paragraph.minimumLineHeight
            let ink = TextStyle.ink(style.color)
            let attrs:[NSAttributedString.Key:Any] = [.font:displayFont,.foregroundColor:ink,.paragraphStyle:paragraph]
            e.typingAttributes = attrs
            e.textStorage?.addAttributes(attrs,range:NSRange(location:0,length:e.string.utf16.count))
            e.backgroundColor = ink.brightnessComponent > 0.85 && ink.saturationComponent < 0.24 ? .darkGray : .white
            e.setFrameSize(NSSize(width:rect.width*scaleFactor+1,height:rect.height*scaleFactor))
            if let lm = e.layoutManager,let tc = e.textContainer {
                lm.ensureLayout(for:tc)
                rect.size.height = max(size*1.25,(lm.usedRect(for:tc).height+3)/scaleFactor)
            }
            status.stringValue = String(format:"%@%@  %.1f pt",style.face ?? fontName,font == nil ? " (approx. preview)" : "",size)
        } else {status.stringValue = String(format:"%.0f × %.0f pt",rect.width,rect.height)}
        let l = rect.minX,r = rect.maxX,t = rect.minY,b = rect.maxY
        points = [local(l,t),local(r,t),local(l,b),local(r,b),local(l,rect.midY),local(r,rect.midY)]
        let a = points[0],z = points[3]
        outline.frame = CGRect(x:min(a.x,z.x)-6,y:min(a.y,z.y)-6,width:abs(a.x-z.x)+12,height:abs(a.y-z.y)+12)
        outline.handles = points.map{outline.convert($0,from:host)}
        outline.needsDisplay = true
        editor?.frame = outline.bounds.insetBy(dx:7,dy:7)
        bar.isHidden = owner?.space?.infoOn == true
        status.isHidden = bounds.width < 600
        for control in bar.arrangedSubviews.compactMap({$0 as? NSButton}) {
            control.controlSize = bounds.width < 460 ? .small : .regular
        }
        let sz = bar.fittingSize
        bar.frame = CGRect(x:(bounds.width-sz.width)/2,y:isFlipped ? bounds.maxY-sz.height-10 : 10,width:sz.width,height:sz.height)
        bar.autoresizingMask = [.minXMargin,.maxXMargin,isFlipped ? .minYMargin : .maxYMargin]
    }
    override func mouseDragged(with event:NSEvent) {
        if stroke != nil {extendMarkup(to:convert(event.locationInWindow,from:nil));return}
        guard let h = drag,let page = pageRef else {if mode=="Select" {super.mouseDragged(with:event)};return}
        resize(h,location(convert(event.locationInWindow,from:nil),page))
        owner?.space?.inspector.updateSize()
    }
    func resize(_ h:Int,_ p:CGPoint) {
        let left = h%2==0
        let w = max(12,left ? start.maxX-p.x : p.x-start.minX)
        var ratio = w/start.width
        if h<4 {
            let dy = h<2 ? start.maxY-p.y : p.y-start.minY
            ratio = max(12/start.width,(w*start.width+dy*start.height)/(start.width*start.width+start.height*start.height))
        }
        rect = start
        rect.size.width *= ratio
        if left {rect.origin.x = start.maxX-rect.width}
        if h<4 {
            size = initialSize*ratio
            rect.size.height *= ratio
            if h<2 {rect.origin.y = start.maxY-rect.height}
        }
        dirty = true
        layoutBox()
    }
    override func mouseUp(with event:NSEvent) {
        if stroke != nil {extendMarkup(to:convert(event.locationInWindow,from:nil));endMarkup();return}
        if mode=="Select" {super.mouseUp(with:event)}
        if drag != nil && dirty {owner?.checkpoint()}
        drag = nil
    }
    @objc func commit() {
        guard let page = pageRef,let doc = owner,let bytes = document?.dataRepresentation() else {return}
        if !dirty {cancelEdit();return}
        var q = query
        if let e = editor {
            q["text"] = e.string
            q["size"] = size
            q["width"] = rect.width
            q["anchor"] = [rect.minX,rect.minY]
            q["fallback"] = fallback.state == .on
        } else {
            q["target"] = [rect.minX,rect.minY,rect.maxX,rect.maxY]
            q["path"] = ""
        }
        do {
            if editor != nil {try style.apply(to:&q)}
            let data = try engine(bytes,q)
            guard let output = PDFDocument(data:data),output.pageCount==doc.pdf.pageCount,doc.snapshot() else {throw Problem(message:"Could not save this change.")}
            let i = doc.pdf.index(for:page)
            resetEdit()
            doc.pdf = output
            doc.refresh(i)
        } catch {
            Diagnostics.shared.failure(.inlineEditFailed, error)
            if LocalFiles.testing {preconditionFailure("Folio could not apply a synthetic edit: "+error.localizedDescription)}
            NSAlert(error:error).runModal()
            if let e = editor {window?.makeFirstResponder(e)}
        }
    }
}
struct Problem: LocalizedError {
    let message:String
    var errorDescription:String? {message}
}
func engine(_ bytes:Data,_ query:[String:Any]) throws -> Data {
    let process = Process(), input = Pipe(), output = Pipe()
    let helper = Bundle.main.resourceURL!.appendingPathComponent("engine/engine")
    if FileManager.default.isExecutableFile(atPath:helper.path) {
        process.executableURL = helper
    } else {
        process.executableURL = URL(fileURLWithPath:"/usr/bin/python3")
        process.arguments = ["-I","-B",Bundle.main.resourceURL!.appendingPathComponent("edit.py").path]
    }
    process.standardInput = input
    process.standardOutput = output
    // External PDF parser warnings may contain user data.
    process.standardError = FileHandle.nullDevice
    var request = try JSONSerialization.data(withJSONObject:query)
    request.append(10)
    request.append(bytes)
    do { try process.run() }
    catch {
        Diagnostics.shared.failure(.engineLaunch, error)
        throw error
    }
    do {
        try input.fileHandleForWriting.write(contentsOf: request)
        try input.fileHandleForWriting.close()
    } catch {
        try? input.fileHandleForWriting.close()
        Diagnostics.shared.failure(.engineIO, error)
        throw error
    }
    let result = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        Diagnostics.shared.record(process.terminationReason == .uncaughtSignal ? .engineSignal : .engineExit,
                                  code: Int(process.terminationStatus))
        throw Problem(message:"The local PDF editor could not run. Check the Folio installation.")
    }
    if let info = try? JSONSerialization.jsonObject(with:result) as? [String:Any] {
        if let message = info["error"] as? String {
            let detail = Diagnostics.Detail(rawValue: info["reason"] as? String ?? "") ?? .unexpected
            Diagnostics.shared.record(.engineRejected, detail)
            throw Problem(message: message)
        }
    } else if !result.starts(with: Data("%PDF-".utf8)) {
        Diagnostics.shared.record(.engineResponse, .malformedResponse)
        throw Problem(message: "The PDF editor returned an invalid response.")
    }
    return result
}
extension Document {
    func edit(_ page: PDFPage, _ x: CGFloat, _ y: CGFloat, _ mode: String) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.prompt = mode == "Add Image" ? "Insert Image" : "Replace Image"
        guard panel.runModal() == .OK, let url = panel.url else {return}
        do {
            try setImage(on:page,x:x,y:y,mode:mode,url:url)
        } catch {
            Diagnostics.shared.failure(.imageFailed, error)
            NSAlert(error:error).runModal()
        }
    }
    func setImage(on page:PDFPage,x:CGFloat,y:CGFloat,mode:String,url:URL) throws {
        guard let bytes = pdf.dataRepresentation() else {throw CocoaError(.fileWriteUnknown)}
        let index = pdf.index(for:page)
        let width = mode == "Add Image" ? min(page.bounds(for:.cropBox).width,180) : view.rect.width
        let query:[String:Any] = ["mode":mode,"x":x,"y":y,"page":index,"width":width,"path":url.path]
        let result = try engine(bytes,query)
        guard let doc = PDFDocument(data:result),doc.pageCount == pdf.pageCount,snapshot() else {throw Problem(message:"Could not apply image edit.")}
        pdf = doc
        refresh(index)
    }
}
