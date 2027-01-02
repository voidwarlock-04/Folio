import Cocoa
import PDFKit

let cobalt = NSColor(srgbRed: 0.04, green: 0.34, blue: 1, alpha: 1)

func glyph(_ name: String, _ size: CGFloat = 16) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
}

func caption(_ text: String, _ size: CGFloat = 13, bold: Bool = false) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: size, weight: bold ? .semibold : .medium)
    field.lineBreakMode = .byTruncatingMiddle
    return field
}

let deskColor = NSColor(name:"FolioDesk") { appearance in
    if appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua {
        return NSColor(srgbRed:0.108,green:0.115,blue:0.143,alpha:1)
    }
    return NSColor(srgbRed:0.926,green:0.932,blue:0.953,alpha:1)
}

class TopView: NSView {
    override var isFlipped: Bool { true }
}

final class PanelContent: TopView {
    var tinted = false
    override func draw(_ dirtyRect:NSRect) {
        guard tinted,!NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else {return}
        let strength:CGFloat = effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? 0.09 : 0.13
        let colors = [NSColor.systemBlue.withAlphaComponent(strength),NSColor.systemIndigo.withAlphaComponent(strength*0.35),NSColor.systemPink.withAlphaComponent(strength*0.55)]
        NSBezierPath(roundedRect:bounds,xRadius:19,yRadius:19).addClip()
        NSGradient(colors:colors)?.draw(in:bounds,angle:85)
    }
}

// Keep interactive content inside AppKit's glass contentView. Older Macs use vibrancy.
final class Glass: TopView {
    let body = PanelContent()
    let material: NSView
    let roundness: CGFloat
    init(_ radius: CGFloat = 24, panel: Bool = false) {
        roundness = radius
        body.tinted = panel
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = radius
            glass.contentView = body
            material = glass
        } else {
            let effect = NSVisualEffectView()
            effect.material = panel ? .sidebar : .popover
            effect.state = .active
            effect.blendingMode = panel ? .behindWindow : .withinWindow
            effect.wantsLayer = true
            effect.layer?.cornerRadius = radius
            effect.layer?.masksToBounds = true
            effect.addSubview(body)
            material = effect
        }
        super.init(frame: .zero)
        addSubview(material)
        body.autoresizingMask = [.width,.height]
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        material.frame = bounds
        body.frame = material.bounds
    }
}

final class ToolButton: NSButton {
    var handler: (() -> Void)?
    var chosen = false { didSet { updateTint() } }
    var strong = false { didSet { updateTint() } }
    var hover = false { didSet { updateTint() } }
    private var tracker: NSTrackingArea?
    init(_ name: String, symbol: String = "", label: Bool = false, pointSize: CGFloat = 16, action: @escaping () -> Void) {
        super.init(frame: .zero)
        handler = action
        title = label ? name : ""
        font = .systemFont(ofSize: 14, weight: .medium)
        if !symbol.isEmpty { image = glyph(symbol, pointSize) }
        imagePosition = label ? (symbol.isEmpty ? .noImage : .imageLeading) : .imageOnly
        isBordered = false
        wantsLayer = true
        focusRingType = .none
        toolTip = name
        setAccessibilityLabel(name)
        target = self
        self.action = #selector(press)
        updateTint()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func press() { handler?() }
    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height/2
        layer?.cornerCurve = .continuous
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracker = tracker { removeTrackingArea(tracker) }
        let area = NSTrackingArea(rect:.zero, options:[.mouseEnteredAndExited,.activeInKeyWindow,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area)
        tracker = area
    }
    override func mouseEntered(with event: NSEvent) { hover = true }
    override func mouseExited(with event: NSEvent) { hover = false }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }
    func updateTint() {
        contentTintColor = chosen ? (strong ? .white : .systemBlue) : .labelColor
        layer?.backgroundColor = (chosen ? (strong ? cobalt : NSColor.systemBlue.withAlphaComponent(0.16)) :
            (hover && isEnabled ? NSColor.labelColor.withAlphaComponent(0.085) : .clear)).cgColor
        if !title.isEmpty {
            attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: contentTintColor ?? .labelColor, .font: font ?? NSFont.systemFont(ofSize: 14)])
        }
        setAccessibilityValue(chosen ? "Selected" : nil)
    }
}

enum Mode: Int, CaseIterable {
    case read, edit, organize
    var label: String { ["Read","Edit","Organize"][rawValue] }
}

final class ModeSwitch: NSView {
    var buttons: [ToolButton] = []
    var compact = false { didSet { if compact != oldValue { invalidateIntrinsicContentSize(); needsLayout = true } } }
    override var intrinsicContentSize: NSSize { NSSize(width: compact ? 140 : 284,height:38) }
    override func layout() {
        super.layout()
        let w = (bounds.width-6)/3
        for (i,b) in buttons.enumerated() {
            b.frame = CGRect(x:3+w*CGFloat(i), y:3,width:w,height:bounds.height-6)
            let label = Mode(rawValue:i)!.label
            b.title = compact ? "" : label
            b.image = compact ? glyph(["book","square.and.pencil","square.grid.2x2"][i]) : nil
            b.imagePosition = compact ? .imageOnly : .noImage
            b.updateTint()
        }
    }
}

final class Workspace: TopView, NSToolbarDelegate, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    weak var owner: Document?
    let modeSwitch = ModeSwitch()
    let titleLabel = NSButton()
    lazy var renamer = RenamePanel(workspace:self)
    let sidebar = Glass(19,panel:true)
    let inspector = Inspector()
    let palette = Glass(22)
    let zoom = Glass(21)
    let actions = Glass(24)
    let searchBar = Glass(21)
    let pageLabel = caption("Pages",16,bold:true)
    let counter = caption("",14,bold:true)
    let searchStatus = caption("",11)
    let sideScroll = NSScrollView()
    let gridScroll = NSScrollView()
    let list = PageBrowser()
    let grid = PageBrowser()
    let background = NSView()
    var mode = Mode.read
    var sidebarOn = true
    var sidebarOverlay = false
    var infoOn = false
    var finding = false
    var fitting = true
    var lastFit = CGSize.zero
    var sharing: NSSharingServicePicker?
    var sharedFolder: URL?
    var titleItem: NSToolbarItem?
    var toolbar: NSToolbar?
    var editButtons: [ToolButton] = []
    var organizeButtons: [ToolButton] = []
    var zoomButtons: [ToolButton] = []
    let separator = NSBox()
    let zoomDivider = NSBox()
    lazy var outline = ToolButton("Page list",symbol:"list.bullet") { [weak self] in self?.pageList() }
    lazy var previous = ToolButton("Previous match",symbol:"chevron.up",pointSize:13) { [weak self] in self?.find(backwards:true) }
    lazy var next = ToolButton("Next match",symbol:"chevron.down",pointSize:13) { [weak self] in self?.find() }
    lazy var closeSearch = ToolButton("Close search",symbol:"xmark",pointSize:13) { [weak self] in self?.toggleFind() }

    func install(in window:NSWindow, document d:Document) {
        owner = d
        d.space = self
        wantsLayer = true
        background.wantsLayer = true
        background.layer?.backgroundColor = deskColor.cgColor
        addSubview(background)
        d.view.backgroundColor = deskColor
        d.view.autoScales = false
        d.view.pageShadowsEnabled = true
        d.view.minScaleFactor = 0.04
        d.view.maxScaleFactor = 10
        d.view.pageBreakMargins = NSEdgeInsets(top:12,left:12,bottom:12,right:12)
        addSubview(d.view)
        for (scroll,browser) in [(sideScroll,list),(gridScroll,grid)] {
            browser.space = self
            browser.isGrid = browser === grid
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.scrollerStyle = .overlay
            scroll.documentView = browser
        }
        sidebar.body.addSubview(pageLabel)
        sidebar.body.addSubview(outline)
        sidebar.body.addSubview(sideScroll)
        gridScroll.isHidden = true
        addSubview(gridScroll)
        for bar in [zoom,palette,actions,sidebar,inspector.panel,searchBar] { addSubview(bar) }
        inspector.setup(self)
        searchBar.body.addSubview(d.search)
        d.search.placeholderString = "Find in document"
        for v in [previous,next,closeSearch,searchStatus] as [NSView] { searchBar.body.addSubview(v) }
        for item in Mode.allCases {
            let b = ToolButton(item.label,label:true) { [weak self] in self?.switchMode(item) }
            b.strong = true
            modeSwitch.addSubview(b)
            modeSwitch.buttons.append(b)
        }
        modeSwitch.buttons[0].chosen = true
        let icons = ["textformat.size","photo","pencil.and.scribble","highlighter","line.diagonal","textformat.abc.dottedunderline"]
        for (i,t) in ["Edit Text","Edit Image","Pen","Highlight","Linework","Outlined Text"].enumerated() {
            let b = ToolButton(t,symbol:icons[i],pointSize:19) { [weak self] in self?.useTool(t) }
            if i == 0 {
                b.title = "T"
                b.font = NSFont(name:"TimesNewRomanPSMT",size:25)
                b.imagePosition = .noImage
            }
            b.toolTip = ["Edit text or click whitespace to add text","Edit an image or click whitespace to insert one","Draw on a page","Drag across text to highlight","Linework — Click a path or drag around a group. Drag the selection or its endpoints.","Outlined Text — Drag around one label, review the paths and type its replacement."][i]
            palette.body.addSubview(b)
            editButtons.append(b)
        }
        zoomButtons = [
            ToolButton("Zoom out",symbol:"minus") { [weak self] in self?.magnify(1/1.2) },
            ToolButton("100%",label:true) { [weak self] in self?.zoomMenu() },
            ToolButton("Zoom in",symbol:"plus") { [weak self] in self?.magnify(1.2) },
            ToolButton("Fit page",symbol:"viewfinder") { [weak self] in self?.fitPage() }
        ]
        for b in zoomButtons { zoom.body.addSubview(b) }
        for (label,symbol) in [("Insert","plus.square"),("Rotate","rotate.right"),("Extract","square.and.arrow.up"),("Delete","trash")] {
            let b = ToolButton(label,symbol:symbol,label:true) { [weak self] in self?.pageCommand(label) }
            actions.body.addSubview(b)
            organizeButtons.append(b)
        }
        actions.body.addSubview(counter)
        for (line,bar) in [(separator,actions),(zoomDivider,zoom)] {
            line.boxType = .separator
            bar.body.addSubview(line)
        }
        let tb = NSToolbar(identifier:"FolioWorkspace")
        toolbar = tb
        tb.delegate = self
        tb.displayMode = .iconOnly
        tb.centeredItemIdentifiers = [.init("modes")]
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        window.toolbar = tb
        window.titlebarAppearsTransparent = false
        let nc = NotificationCenter.default
        nc.addObserver(self,selector:#selector(pageChanged),name:.PDFViewPageChanged,object:d.view)
        nc.addObserver(self,selector:#selector(zoomChanged),name:.PDFViewScaleChanged,object:d.view)
        nc.addObserver(self,selector:#selector(updateTitle),name:NSWindow.didUpdateNotification,object:window)
        updateTitle()
        reload(0)
        needsLayout = true
        layoutSubtreeIfNeeded()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            background.layer?.backgroundColor = deskColor.cgColor
            owner?.view.backgroundColor = deskColor.usingColorSpace(.sRGB) ?? deskColor
        }
        list.needsDisplay = true
        grid.needsDisplay = true
        sidebar.body.needsDisplay = true
        inspector.panel.body.needsDisplay = true
    }
    @objc func updateTitle() {
        let title = owner?.displayName ?? "Untitled"
        guard titleLabel.title != title else {return}
        titleLabel.title = title
        titleLabel.toolTip = title + " — Click to rename"
        titleLabel.setAccessibilityLabel("Rename " + title)
        if inspector.kind == "Info" && infoOn {inspector.sync()}
    }
    @objc func showRename() { renamer.show() }
    func toolbarAllowedItemIdentifiers(_ toolbar:NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("panel"),.init("title"),.flexibleSpace,.init("modes"),.flexibleSpace,.init("find"),.init("convert"),.init("info"),.init("share")]
    }
    func toolbarDefaultItemIdentifiers(_ toolbar:NSToolbar) -> [NSToolbarItem.Identifier] { toolbarAllowedItemIdentifiers(toolbar) }
    func toolbar(_ toolbar:NSToolbar, itemForItemIdentifier id:NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag:Bool) -> NSToolbarItem? {
        let t = NSToolbarItem(itemIdentifier:id)
        t.target = self
        switch id.rawValue {
        case "title":
            let logo = NSImageView()
            logo.image = NSApp.applicationIconImage
            logo.widthAnchor.constraint(equalToConstant:28).isActive = true
            logo.heightAnchor.constraint(equalToConstant:28).isActive = true
            titleLabel.isBordered = false
            titleLabel.font = .systemFont(ofSize:15,weight:.semibold)
            titleLabel.image = glyph("chevron.down",10)
            titleLabel.imagePosition = .imageTrailing
            titleLabel.imageHugsTitle = true
            titleLabel.cell?.lineBreakMode = .byTruncatingMiddle
            titleLabel.target = self
            titleLabel.action = #selector(showRename)
            let label = NSStackView(views:[logo,titleLabel])
            label.spacing = 6
            titleLabel.widthAnchor.constraint(lessThanOrEqualToConstant:185).isActive = true
            titleLabel.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
            t.view = label
            t.label = "Rename…"
            t.action = #selector(showRename)
            t.visibilityPriority = .low
            t.isBordered = false
            titleItem = t
        case "modes":
            t.label = "Mode"
            t.view = modeSwitch
            t.visibilityPriority = .user
            t.isBordered = true
            modeSwitch.frame.size = modeSwitch.intrinsicContentSize
            let menu = NSMenu()
            for mode in Mode.allCases {
                let m = menu.addItem(withTitle:mode.label,action:#selector(modeItem(_:)),keyEquivalent:"")
                m.tag = mode.rawValue
                m.target = self
            }
            let entry = NSMenuItem(title:"Mode",action:nil,keyEquivalent:"")
            entry.submenu = menu
            t.menuFormRepresentation = entry
        case "panel": t.image = glyph("sidebar.left"); t.label = "Toggle Sidebar"; t.action = #selector(toggleSidebar)
        case "find": t.image = glyph("magnifyingglass"); t.label = "Find"; t.action = #selector(toggleFind)
        case "info": t.image = glyph("info.circle"); t.label = "Inspector"; t.action = #selector(toggleInfo)
        case "convert": t.image = glyph("arrow.triangle.2.circlepath"); t.label = "Convert"; t.action = #selector(conversionMenu(_:))
        case "share": t.image = glyph("square.and.arrow.up"); t.label = "Share"; t.action = #selector(share)
        default: return nil
        }
        t.toolTip = t.label
        return t
    }
    @objc func modeItem(_ item:NSMenuItem) { if let m = Mode(rawValue:item.tag) { switchMode(m) } }
    func finish() -> Bool {
        guard let v = owner?.view else {return false}
        if v.dirty { v.commit() }
        if v.dirty { return false }
        if v.pageRef != nil || v.vector != nil {v.cancelEdit()}
        return true
    }
    func switchMode(_ newMode: Mode) {
        guard mode != newMode,let d = owner,finish() else {return}
        let i = mode == .organize ? (grid.selection.min() ?? 0) : current
        mode = newMode
        for (idx,b) in modeSwitch.buttons.enumerated() {b.chosen = idx == mode.rawValue}
        sidebarOverlay = false
        infoOn = false
        finding = false
        d.view.tools.selectItem(withTitle:newMode == .edit ? "Edit Text" : "Select")
        if mode == .organize {
            grid.selection = [i]
            grid.anchor = i
            d.view.document = nil
        } else if d.view.document == nil {
            d.view.document = d.pdf
        }
        lastFit = .zero
        toolChanged()
        layoutSubtreeIfNeeded()
        if mode == .organize {
            grid.reveal(i)
            window?.makeFirstResponder(grid)
        } else {
            go(i)
            window?.makeFirstResponder(d.view)
        }
    }
    func useTool(_ tool:String) {
        guard let v = owner?.view else {return}
        if mode != .edit {switchMode(.edit)}
        guard mode == .edit,finish() else {return}
        v.tools.selectItem(withTitle:tool)
        v.toolTip = v.vectorMode ? editButtons[tool=="Linework" ? 4 : 5].toolTip : nil
        toolChanged()
        window?.makeFirstResponder(v)
        if tool == "Highlight",let s = v.currentSelection,!(s.string ?? "").isEmpty {v.highlight(s)}
    }
    func toolChanged() {
        let active = owner?.view.mode.replacingOccurrences(of:"Add ",with:"Edit ")
        for (i,b) in editButtons.enumerated() {
            b.chosen = ["Edit Text","Edit Image","Pen","Highlight","Linework","Outlined Text"][i] == active
        }
        inspector.sync()
        owner?.view.warmIndex()
        updateSelection()
        needsLayout = true
    }
    func editorEnded() {
        if mode == .edit {infoOn = false;needsLayout = true}
    }
    func editingBegan() {
        if mode != .edit {
            mode = .edit
            for (i,b) in modeSwitch.buttons.enumerated() { b.chosen = i == 1 }
        }
        infoOn = bounds.width >= 785
        if infoOn { sidebarOverlay = false }
        toolChanged()
        layoutSubtreeIfNeeded()
    }
    @objc func toggleSidebar() {
        if mode == .organize {switchMode(.read);sidebarOn = true; sidebarOverlay = bounds.width < 700}
        else if sidebarOverlay {sidebarOverlay = false; if canDockSidebar {sidebarOn = false}}
        else if canDockSidebar { sidebarOn.toggle() }
        else {sidebarOverlay.toggle(); if sidebarOverlay {infoOn = false}}
        needsLayout = true
    }
    @objc func toggleInfo() {
        infoOn.toggle()
        if infoOn { sidebarOverlay = false; inspector.sync() }
        needsLayout = true
    }
    @objc func toggleFind() {
        guard let d = owner else {return}
        if !finding {
            if mode == .organize { switchMode(.read) }
            guard finish() else {return}
            finding = true
            searchStatus.stringValue = ""
            needsLayout = true
            layoutSubtreeIfNeeded()
            window?.makeFirstResponder(d.search)
            d.search.selectText(nil)
        } else {
            finding = false
            d.view.clearSelection()
            window?.makeFirstResponder(d.view)
            needsLayout = true
        }
    }
    func find(backwards:Bool = false) {
        guard let d = owner else {return}
        if !finding {toggleFind();return}
        let s = d.search.stringValue
        searchStatus.stringValue = ""
        if s.isEmpty {d.view.clearSelection();return}
        let opts:String.CompareOptions = backwards ? [.caseInsensitive,.backwards] : .caseInsensitive
        guard let hit = d.pdf.findString(s,fromSelection:d.view.currentSelection,withOptions:opts) ?? d.pdf.findString(s,fromSelection:nil,withOptions:opts) else {
            d.view.clearSelection()
            searchStatus.stringValue = "No match"
            return
        }
        d.view.setCurrentSelection(hit,animate:true)
        d.view.go(to:hit)
        if let page = hit.pages.first {searchStatus.stringValue = "p. \(d.pdf.index(for:page)+1)"}
    }
    var current:Int {
        guard let d = owner, let page = d.view.currentPage, page.document === d.pdf else {return 0}
        let i = d.pdf.index(for:page)
        return i < d.pdf.pageCount ? i : 0
    }
    func go(_ i:Int) {
        guard let d = owner, i >= 0, i < d.pdf.pageCount, let page = d.pdf.page(at:i) else {return}
        if fitting {fitPage(page)}
        else if d.view.currentPage !== page {d.view.go(to:page)}
        list.selection = [i]
        list.reveal(i)
        if sidebarOverlay { sidebarOverlay = false; needsLayout = true }
    }
    @objc func pageChanged() {
        guard owner?.view.document != nil,mode != .organize else {return}
        let i = current
        owner?.view.warmIndex()
        list.selection = [i]
        if !sidebar.isHidden {list.reveal(i)}
        if infoOn && owner?.view.pageRef == nil {inspector.sync()}
    }
    func reload(_ i:Int) {
        list.invalidate()
        grid.invalidate()
        grid.selection = [i]
        grid.anchor = i
        list.selection = [i]
        lastFit = .zero
        updateSelection()
        if infoOn {inspector.sync()}
        needsLayout = true
    }
    func updateSelection() {
        let n = grid.selection.count
        counter.stringValue = "\(n) page" + (n == 1 ? "" : "s") + " selected"
        for (i,b) in organizeButtons.enumerated() {b.isEnabled = i == 0 || (n>0 && (i != 3 || n < (owner?.pdf.pageCount ?? 0)))}
        grid.needsDisplay = true
    }
    func magnify(_ ratio:CGFloat) {
        if mode == .organize {
            if (ratio > 1 && grid.columns>1) || (ratio < 1 && grid.columns < grid.maxColumns) {
                grid.columnDelta += ratio>1 ? -1 : 1
                needsLayout = true
            }
            return
        }
        guard let v = owner?.view else {return}
        fitting = false
        v.scaleFactor = min(v.maxScaleFactor,max(v.minScaleFactor,v.scaleFactor*ratio))
        zoomChanged()
    }
    func centerPage(_ page:PDFPage) {
        guard fitting,let view = owner?.view,let host = view.documentView else {return}
        let paper = host.convert(view.convert(page.bounds(for:.cropBox),from:page),from:view)
        let visible = host.visibleRect
        if visible.height>0 && paper.height<=visible.height {
            host.scroll(CGPoint(x:visible.minX,y:paper.midY-visible.height/2))
        }
    }
    func fitPage(_ target:PDFPage? = nil) {
        if mode == .organize {grid.columnDelta = 0;needsLayout = true;return}
        guard let d = owner, let p = target ?? d.view.pageRef ?? d.pdf.page(at:current), d.view.bounds.width>0 else {return}
        fitting = true
        let b = p.bounds(for:.cropBox)
        let swap = p.rotation % 180 != 0
        let s = d.view.bounds.size
        let factor = min((s.width-36)/max(1,swap ? b.height : b.width),(s.height-24)/max(1,swap ? b.width : b.height))
        lastFit = s
        d.view.scaleFactor = max(0.04,min(10,factor))
        if d.view.currentPage !== p {d.view.go(to:p)}
        centerPage(p)
        zoomChanged()
    }
    @objc func zoomChanged() {
        guard zoomButtons.count == 4, let v = owner?.view else {return}
        zoomButtons[1].title = "\(Int((v.scaleFactor*100).rounded()))%"
        zoomButtons[1].updateTint()
    }
    func zoomMenu() {
        let menu = NSMenu()
        for n in [25,50,75,85,100,125,150,200,300,400,600,800,1000] {
            let m = menu.addItem(withTitle:"\(n)%",action:#selector(zoomPreset(_:)),keyEquivalent:"")
            m.target = self
            m.tag = n
        }
        menu.popUp(positioning:nil,at:.zero,in:zoomButtons[1])
    }
    @objc func zoomPreset(_ m:NSMenuItem) { magnify(CGFloat(m.tag)/100/(owner?.view.scaleFactor ?? 1)) }
    func pageList() {
        let menu = NSMenu()
        for i in 0..<(owner?.pdf.pageCount ?? 0) {
            let m = menu.addItem(withTitle:"Page \(i+1)",action:#selector(jump(_:)),keyEquivalent:"")
            m.target = self
            m.tag = i
            if i == current {m.state = .on}
        }
        menu.popUp(positioning:menu.item(at:current),at:.zero,in:outline)
    }
    @objc func jump(_ m:NSMenuItem) { if finish() {go(m.tag)} }
    func shareURL(_ d:Document) throws -> URL {
        if let file = d.fileURL,!d.isDocumentEdited {return file}
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try LocalFiles.prepare(folder)
        sharedFolder = folder
        let url = folder.appendingPathComponent(d.fileURL?.lastPathComponent ?? "Folio.pdf")
        try LocalFiles.write(d.data(ofType:"com.adobe.pdf"),to:url)
        return url
    }
    @objc func share() {
        guard finish(),let d = owner,sharing == nil else {return}
        do {
            let url = try shareURL(d)
            let picker = NSSharingServicePicker(items:[url])
            sharing = picker
            picker.delegate = self
            picker.show(relativeTo:CGRect(x:bounds.maxX-52,y:4,width:30,height:12),of:self,preferredEdge:.maxY)
        } catch {clearShare();NSAlert(error:error).runModal()}
    }
    func clearShare() {
        if let folder = sharedFolder {try? FileManager.default.removeItem(at:folder)}
        sharedFolder = nil
        sharing = nil
    }
    func sharingServicePicker(_ sharingServicePicker:NSSharingServicePicker,didChoose service:NSSharingService?) {
        if service == nil {clearShare()}
    }
    func sharingServicePicker(_ sharingServicePicker:NSSharingServicePicker,delegateFor sharingService:NSSharingService) -> NSSharingServiceDelegate? {self}
    func sharingService(_ sharingService:NSSharingService,didShareItems items:[Any]) {clearShare()}
    func sharingService(_ sharingService:NSSharingService,didFailToShareItems items:[Any],error:Error) {clearShare()}
    var canDockSidebar:Bool { bounds.width >= (infoOn ? 945 : 700) }
    var dockInspector:Bool {bounds.width >= 785}
    override func layout() {
        super.layout()
        guard let d = owner,zoomButtons.count==4 else {return}
        let width = bounds.width, height = bounds.height
        let organizing = mode == .organize
        let editing = mode == .edit
        background.frame = bounds
        if modeSwitch.compact != (width < 675) {modeSwitch.compact = width < 675}
        if titleItem?.isHidden != (width < 760) {titleItem?.isHidden = width < 760}
        let side:CGFloat = !organizing && ((canDockSidebar && sidebarOn) || sidebarOverlay) ? min(200,max(154,width*0.15)) : 0
        let left = canDockSidebar ? side : 0
        let right:CGFloat = infoOn ? min(285,max(232,width*0.21)) : 0
        let usable = width - left - (dockInspector ? right : 0)
        sidebar.isHidden = side == 0
        if side>0 {
            sidebar.frame = CGRect(x:0,y:0,width:side,height:height)
            pageLabel.frame = CGRect(x:20,y:16,width:side-62,height:24)
            outline.frame = CGRect(x:side-48,y:10,width:36,height:34)
            sideScroll.frame = CGRect(x:0,y:50,width:side,height:max(1,height-50))
            list.arrange(in:sideScroll)
        }
        inspector.panel.isHidden = !infoOn
        if infoOn {
            inspector.panel.frame = CGRect(x:width-right,y:0,width:right,height:height)
            inspector.arrange(width:right,height:height)
        }
        searchBar.isHidden = !finding
        if finding {
            let w = min(width-20,395)
            searchBar.frame = CGRect(x:width-w-10,y:9,width:w,height:40)
            d.search.frame = CGRect(x:10,y:7,width:w-170,height:26)
            searchStatus.frame = CGRect(x:w-154,y:12,width:58,height:16)
            for (i,b) in [previous,next,closeSearch].enumerated() {b.frame = CGRect(x:w-96+CGFloat(i)*30,y:5,width:30,height:30)}
        }
        let top:CGFloat = finding ? 52 : 0
        actions.isHidden = !organizing
        gridScroll.isHidden = !organizing
        d.view.isHidden = organizing
        zoom.isHidden = organizing || height < 300
        palette.isHidden = !editing
        if organizing {
            let w = min(usable-20,620)
            actions.frame = CGRect(x:(usable-w)/2,y:14,width:w,height:46)
            counter.isHidden = w < 510
            separator.isHidden = counter.isHidden
            counter.frame = CGRect(x:19,y:13,width:125,height:21)
            separator.frame = CGRect(x:145,y:11,width:1,height:24)
            let lead:CGFloat = counter.isHidden ? 7 : 155
            let step = (w-lead-7)/4
            for (i,b) in organizeButtons.enumerated() {
                b.imagePosition = step < 95 ? .imageOnly : .imageLeading
                b.imageHugsTitle = true
                b.frame = CGRect(x:lead+CGFloat(i)*step,y:5,width:step,height:36)
            }
            gridScroll.frame = CGRect(x:0,y:73,width:usable,height:max(1,height-73))
            grid.arrange(in:gridScroll)
            return
        }
        if editing {
            let w = min(usable-14,318)
            let step = (w-12)/CGFloat(editButtons.count)
            palette.frame = CGRect(x:left+(usable-w)/2,y:top+10,width:w,height:42)
            for (i,b) in editButtons.enumerated() {b.frame = CGRect(x:6+CGFloat(i)*step,y:4,width:step,height:34)}
        }
        let y:CGFloat = top+(editing ? 56 : 10)
        let bottom:CGFloat = zoom.isHidden ? 4 : 56
        let f = CGRect(x:left,y:y,width:usable,height:max(1,height-y-bottom))
        if d.view.frame != f {d.view.frame = f}
        if fitting && lastFit != f.size {fitPage()}
        zoom.frame = CGRect(x:left+(usable-198)/2,y:height-49,width:198,height:40)
        for (i,b) in zoomButtons.enumerated() {
            b.frame = CGRect(x:[6,46,106,154][i],y:4,width:i == 1 ? 60 : 38,height:32)
        }
        zoomDivider.frame = CGRect(x:149,y:9,width:1,height:22)
        d.view.layoutBox()
    }
}

/// Keep edits in memory while AppKit coordinates a rename with other file presenters.
final class RenamePanel: NSViewController {
    weak var workspace: Workspace?
    private weak var popover: NSPopover?
    let name = NSTextField()
    let notice = NSTextField(wrappingLabelWithString:"")
    let submit = NSButton()
    private var moving = false

    init(workspace:Workspace) {
        self.workspace = workspace
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder:NSCoder) {fatalError()}

    override func loadView() {
        view = TopView(frame:NSRect(x:0,y:0,width:326,height:149))
        let heading = caption("Document name",14,bold:true)
        heading.frame = NSRect(x:18,y:13,width:280,height:20)
        name.frame = NSRect(x:16,y:42,width:254,height:26)
        name.bezelStyle = .roundedBezel
        name.setAccessibilityLabel("Document name")
        name.cell?.isScrollable = true
        name.target = self
        name.action = #selector(apply)
        let suffix = caption(".pdf")
        suffix.textColor = .secondaryLabelColor
        suffix.frame = NSRect(x:275,y:45,width:40,height:20)
        notice.font = .systemFont(ofSize:11)
        notice.textColor = .secondaryLabelColor
        notice.frame = NSRect(x:18,y:72,width:290,height:32)
        let cancel = NSButton(title:"Cancel",target:self,action:#selector(dismissPanel))
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x:132,y:106,width:82,height:32)
        submit.frame = NSRect(x:214,y:106,width:102,height:32)
        submit.bezelStyle = .rounded
        submit.keyEquivalent = "\r"
        submit.target = self
        submit.action = #selector(apply)
        for control in [heading,name,suffix,notice,cancel,submit] as [NSView] {view.addSubview(control)}
    }
    func show() {
        guard let ui = workspace, let d = ui.owner,!moving else {return}
        if popover?.isShown == true {name.selectText(nil);return}
        _ = view
        let saved = d.fileURL != nil
        name.stringValue = d.fileURL?.deletingPathExtension().lastPathComponent ?? d.displayName
        name.isEnabled = true
        submit.isEnabled = true
        submit.title = saved ? "Rename" : "Save As…"
        notice.textColor = .secondaryLabelColor
        notice.stringValue = saved ? "Renames this PDF in its current folder." : "Choose a folder to save this new PDF."
        let pop = NSPopover()
        pop.behavior = .transient
        pop.contentViewController = self
        popover = pop
        if ui.titleLabel.window != nil && !ui.titleLabel.isHiddenOrHasHiddenAncestor && ui.titleItem?.isHidden == false {
            pop.show(relativeTo:ui.titleLabel.bounds,of:ui.titleLabel,preferredEdge:.minY)
        } else {
            pop.show(relativeTo:NSRect(x:ui.bounds.midX,y:0,width:1,height:1),of:ui,preferredEdge:.maxY)
        }
        view.window?.makeFirstResponder(name)
        name.selectText(nil)
    }
    @objc func dismissPanel() {popover?.performClose(nil)}
    @objc func apply() {
        guard let d = workspace?.owner,!moving else {return}
        var base = name.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        if base.lowercased().hasSuffix(".pdf") {base.removeLast(4)}
        let filename = base + ".pdf"
        guard !base.isEmpty, !base.hasPrefix("."), filename.utf8.count <= 255,
              base.rangeOfCharacter(from:CharacterSet(charactersIn:"/:").union(.controlCharacters)) == nil else {
            warn("Enter a valid name without a leading dot, slash or colon.")
            return
        }
        guard let file = d.fileURL else {
            dismissPanel()
            guard let w = workspace?.window else {return}
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = filename
            panel.beginSheetModal(for:w) { result in
                guard result == .OK, let url = panel.url else {return}
                d.save(to:url,ofType:"com.adobe.pdf",for:.saveAsOperation) { error in
                    if let error = error {d.presentError(error)}
                }
            }
            return
        }
        let destination = file.deletingLastPathComponent().appendingPathComponent(filename)
        if destination == file {dismissPanel();return}
        guard !FileManager.default.fileExists(atPath:destination.path) else {
            warn("A file with that name already exists. Choose a different name.")
            return
        }
        moving = true
        submit.isEnabled = false
        name.isEnabled = false
        d.move(to:destination) { [weak self] error in
            guard let self = self else {return}
            self.moving = false
            self.name.isEnabled = true
            self.submit.isEnabled = true
            if let error = error {
                Diagnostics.shared.failure(.renameFailed,error)
                self.dismissPanel()
                d.presentError(error)
                return
            }
            self.workspace?.updateTitle()
            self.dismissPanel()
        }
    }
    func warn(_ reason:String) {
        notice.textColor = .systemRed
        notice.stringValue = reason
        name.selectText(nil)
    }
}
