import Cocoa
import PDFKit

/// Both page views render only visible thumbnails. Cache ownership is per document.
final class PageBrowser: TopView {
    weak var space: Workspace?
    var isGrid = false
    var selection: Set<Int> = [] { didSet { if selection != oldValue { needsDisplay = true } } }
    var anchor = 0
    var columns = 1
    var columnDelta = 0
    var maxColumns = 6
    var step:CGFloat = 150, row:CGFloat = 200, inset:CGFloat = 0
    private var origin:CGPoint?
    private var picked:Int?
    private var drop:Int? { didSet { needsDisplay = true } }
    private var reduceOnClick = false
    private let images = NSCache<NSNumber,NSImage>()
    var total:Int {space?.owner?.pdf.pageCount ?? 0}
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool {true}
    override var acceptsFirstResponder:Bool {true}
    func invalidate() {
        images.removeAllObjects()
        images.countLimit = isGrid ? 32 : 24
        anchor = max(0,min(anchor,total-1))
        needsDisplay = true
    }
    func arrange(in scroll:NSScrollView) {
        let size = scroll.contentSize
        guard size.width>0 else {return}
        maxColumns = min(8,max(1,Int(size.width/140)))
        let oldCount = columns
        columns = isGrid ? min(maxColumns,max(1,min(6,Int((size.width+18)/260))+columnDelta)) : 1
        if columns != oldCount {needsDisplay = true}
        inset = isGrid ? max(10,(size.width-min(size.width*0.91,CGFloat(columns)*326))/2) : 0
        step = (size.width-2*inset)/CGFloat(columns)
        row = isGrid ? min(step*1.32,max(220,(size.height-12)/(columnDelta < 0 ? 1 : 2))) : step*1.12+24
        let target = NSSize(width:size.width,height:max(size.height,CGFloat((total+columns-1)/columns)*row+10))
        if frame.size != target {frame.size = target; needsDisplay = true}
    }
    func reveal(_ index:Int) {
        guard index>=0,index<total else {return}
        let r = cell(index)
        if !visibleRect.contains(r) {scrollToVisible(r)}
    }
    func cell(_ i:Int) -> CGRect {
        CGRect(x:inset+CGFloat(i%columns)*step,y:5+CGFloat(i/columns)*row,width:step,height:row)
    }
    func paper(_ i:Int, _ page:PDFPage) -> CGRect {
        let box = page.bounds(for:.cropBox)
        let swap = page.rotation % 180 != 0
        let ratio = max(1,swap ? box.height : box.width)/max(1,swap ? box.width : box.height)
        let r = cell(i)
        let h = min((r.width-(isGrid ? 26 : 34))/ratio,max(1,r.height-(isGrid ? 51 : 42)))
        return CGRect(x:r.midX-h*ratio/2,y:r.midY-h/2-13,width:h*ratio,height:h).integral
    }
    func index(at point:CGPoint) -> Int? {
        let col = Int(floor((point.x-inset)/step))
        let idx = Int(floor((point.y-5)/row))*columns+col
        guard col>=0,col<columns,idx>=0,idx<total else {return nil}
        return idx
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let pdf = space?.owner?.pdf, total>0 else {return}
        let first = max(0,Int((dirtyRect.minY-5)/row)*columns)
        let end = min(total,(Int(dirtyRect.maxY/row)+1)*columns)
        guard first < end else {return}
        for i in first..<end {
            guard let page = pdf.page(at:i) else {continue}
            let r = paper(i,page)
            let border = NSBezierPath(roundedRect:r,xRadius:isGrid ? 7 : 5,yRadius:isGrid ? 7 : 5)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = NSSize(width:0,height:-2)
            shadow.shadowColor = .black.withAlphaComponent(0.18)
            shadow.set()
            NSColor.white.setFill()
            border.fill()
            NSGraphicsContext.restoreGraphicsState()
            let image:NSImage
            if let cached = images.object(forKey:i as NSNumber) { image = cached }
            else {
                let edge:CGFloat = isGrid ? 660 : 348
                image = page.thumbnail(of:NSSize(width:edge,height:edge),for:.cropBox)
                images.setObject(image,forKey:i as NSNumber)
            }
            NSGraphicsContext.saveGraphicsState()
            border.addClip()
            image.draw(in:r,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:[.interpolation:NSImageInterpolation.high.rawValue])
            NSGraphicsContext.restoreGraphicsState()
            let chosen = selection.contains(i)
            if chosen {
                cobalt.setStroke()
                let ring = NSBezierPath(roundedRect:r.insetBy(dx:-1,dy:-1),xRadius:isGrid ? 8 : 6,yRadius:isGrid ? 8 : 6)
                ring.lineWidth = isGrid ? 3.5 : 2.5
                ring.stroke()
                if isGrid {
                    let badge = CGRect(x:r.maxX-36,y:r.minY+9,width:26,height:26)
                    let path = NSBezierPath(ovalIn:badge)
                    cobalt.setFill()
                    path.fill()
                    NSColor.white.setStroke()
                    path.lineWidth = 1.5
                    path.stroke()
                    let check = NSBezierPath()
                    check.move(to:.init(x:badge.midX-6,y:badge.midY))
                    check.line(to:.init(x:badge.midX-2,y:badge.midY+4))
                    check.line(to:.init(x:badge.midX+6,y:badge.midY-4))
                    check.lineWidth = 2.3
                    check.lineCapStyle = .round
                    check.stroke()
                }
            }
            let number = "\(i+1)" as NSString
            let font = NSFont.monospacedDigitSystemFont(ofSize:isGrid ? 16 : 13,weight:chosen ? .semibold : .medium)
            let att:[NSAttributedString.Key:Any] = [.font:font,.foregroundColor:chosen ? NSColor.systemBlue : NSColor.labelColor]
            number.draw(at:.init(x:r.midX-number.size(withAttributes:att).width/2,y:r.maxY+7),withAttributes:att)
        }
        if let drop = drop {
            let r = cell(min(drop,total-1))
            let x = drop == total ? r.maxX-4 : r.minX+1
            cobalt.setFill()
            NSBezierPath(roundedRect:CGRect(x:x,y:r.minY+10,width:3,height:r.height-28),xRadius:1.5,yRadius:1.5).fill()
        }
    }
    func choose(_ i:Int,flags:NSEvent.ModifierFlags = []) {
        guard isGrid else { if space?.finish()==true {space?.go(i)};return }
        if flags.contains(.shift) {
            selection = Set(min(anchor,i)...max(anchor,i))
        } else if flags.contains(.command) {
            if !selection.insert(i).inserted {selection.remove(i)}
            anchor = i
        } else {selection = [i];anchor = i}
        space?.updateSelection()
    }
    override func mouseDown(with event:NSEvent) {
        let p = convert(event.locationInWindow,from:nil)
        guard let i = index(at:p) else {return}
        window?.makeFirstResponder(self)
        reduceOnClick = isGrid && selection.contains(i) && event.modifierFlags.intersection([.command,.shift]).isEmpty
        if !reduceOnClick {choose(i,flags:event.modifierFlags)}
        guard isGrid else {return}
        if event.clickCount == 2 {
            choose(i)
            space?.switchMode(.read)
            return
        }
        origin = p
        picked = selection.contains(i) ? i : nil
    }
    override func mouseDragged(with event:NSEvent) {
        guard isGrid,picked != nil,let start = origin else {return}
        let p = convert(event.locationInWindow,from:nil)
        guard hypot(p.x-start.x,p.y-start.y)>4 else {return}
        _ = autoscroll(with:event)
        let col = min(columns,max(0,Int(round((p.x-inset)/step))))
        drop = min(total,max(0,Int(floor((p.y-5)/row))*columns+col))
    }
    override func mouseUp(with event:NSEvent) {
        if let dest = drop { space?.moveSelection(to:dest) }
        else if reduceOnClick,let i = picked {choose(i)}
        drop = nil; picked = nil; origin = nil; reduceOnClick = false
    }
    @objc override func selectAll(_ sender:Any?) {
        if isGrid { selection = Set(0..<total);space?.updateSelection() }
    }
    override func keyDown(with event:NSEvent) {
        let i = selection.min() ?? 0
        if isGrid && event.modifierFlags.contains(.option) && [123,124].contains(event.keyCode) {
            space?.moveSelection(to:event.keyCode==123 ? i-1 : (selection.max() ?? i)+2)
            return
        }
        switch event.keyCode {
        case 51,117: if isGrid && !selection.isEmpty {space?.pageCommand("Delete")}
        case 36,53: space?.switchMode(.read)
        case 123,124,125,126:
            let delta = [123:-1,124:1,125:columns,126:-columns][Int(event.keyCode)]!
            let next = min(total-1,max(0,i+delta))
            choose(next,flags:event.modifierFlags);reveal(next)
        default:super.keyDown(with:event)
        }
    }
}

extension Workspace {
    func moveSelection(to destination:Int) {
        guard let d = owner,!grid.selection.isEmpty else {return}
        let ids = grid.selection.sorted()
        let pages = ids.compactMap{d.pdf.page(at:$0)}
        let index = max(0,min(d.pdf.pageCount-ids.count,destination-ids.filter{$0<destination}.count))
        let moved = Set(index..<(index+ids.count))
        guard moved != grid.selection,pages.count==ids.count,d.snapshot() else {return}
        d.view.document = nil
        for i in ids.reversed() {d.pdf.removePage(at:i)}
        for (offset,p) in pages.enumerated() {d.pdf.insert(p,at:index+offset)}
        d.refresh(index)
        grid.selection = moved
        grid.anchor = index
        updateSelection()
        grid.reveal(index)
    }
    func extracted() -> PDFDocument {
        let subset = PDFDocument()
        for i in grid.selection.sorted() {
            if let page = owner?.pdf.page(at:i)?.copy() as? PDFPage {subset.insert(page,at:subset.pageCount)}
        }
        return subset
    }
    func pageCommand(_ name:String) {
        guard let d = owner else {return}
        let ids = grid.selection.sorted()
        let start = ids.first ?? 0
        switch name {
        case "Insert":
            let menu = NSMenu()
            for label in ["Insert PDF…","Blank Page"] {
                let m = menu.addItem(withTitle:label,action:#selector(insertItem(_:)),keyEquivalent:"")
                m.target = self
            }
            menu.popUp(positioning:nil,at:.zero,in:organizeButtons[0])
        case "Extract":
            guard !ids.isEmpty else {return}
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = "Extracted Pages.pdf"
            if panel.runModal() == .OK,let url = panel.url {
                do {
                    guard let bytes = extracted().dataRepresentation() else {throw CocoaError(.fileWriteUnknown)}
                    try bytes.write(to:url,options:.atomic)
                } catch { Diagnostics.shared.failure(.saveFailed,error);NSAlert(error:error).runModal() }
            }
        case "Delete":
            guard ids.count<d.pdf.pageCount,!ids.isEmpty,d.snapshot() else {NSSound.beep();return}
            d.view.document = nil
            for i in ids.reversed() {d.pdf.removePage(at:i)}
            d.refresh(min(start,d.pdf.pageCount-1))
        case "Rotate":
            guard !ids.isEmpty,d.snapshot() else {return}
            for i in ids {
                if let p = d.pdf.page(at:i) {p.rotation = (p.rotation+90)%360}
            }
            d.refresh(start)
            grid.selection = Set(ids)
            updateSelection()
        default: break
        }
    }
    @objc func insertItem(_ item:NSMenuItem) {
        guard let d = owner else {return}
        var document:PDFDocument?
        if item.title != "Blank Page" {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.pdf]
            guard panel.runModal() == .OK,let url = panel.url else {return}
            guard let source = PDFDocument(url:url),!source.isEncrypted,source.pageCount>0 else {
                Diagnostics.shared.record(.insertFailed)
                NSAlert(error:Problem(message:"Choose an unencrypted PDF with at least one page.")).runModal()
                return
            }
            document = source
        }
        guard d.snapshot() else {return}
        let position = (grid.selection.max() ?? (d.pdf.pageCount-1))+1
        d.view.document = nil
        if let document = document {
            insert(document,into:d.pdf,at:position)
        } else {
            d.pdf.insert(blank(),at:position)
        }
        d.refresh(position)
        grid.selection = Set(position..<(position+(document?.pageCount ?? 1)))
        updateSelection()
        layoutSubtreeIfNeeded()
        grid.reveal(position)
    }
}
