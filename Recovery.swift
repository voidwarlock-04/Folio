import AppKit
import PDFKit
import Darwin

// Recovery is private document storage. Never pass this data to Diagnostics.
struct PendingEdit: Codable {
    enum Kind: String, Codable { case text = "Edit Text", image = "Edit Image", add = "Add Text", outlines = "Outlined Text", paths = "Linework" }
    let kind: Kind
    let page: Int
    let x: Double
    let y: Double
    let rect: CGRect
    let text: String?
    let size: Double
    let fallback: Bool
    var format: TextStyle? = nil
    var angle: Double? = nil
    var path: PathDraft? = nil
}

final class RecoveryJournal {
    struct State: Codable {
        let revision: UUID
        let timestamp: Date
        let draft: PendingEdit?
    }
    let folder: URL
    private let fd: Int32
    private var revision: UUID?
    private var manifest: URL { folder.appendingPathComponent("State.plist") }
    private func pdfURL(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".pdf") }

    // A kernel lock distinguishes a crashed process from a second running copy.
    private init?(_ url: URL) throws {
        folder = url
        let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoPermission) }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let busy = errno == EWOULDBLOCK
            Darwin.close(descriptor)
            if busy { return nil }
            throw CocoaError(.fileReadNoPermission)
        }
        fd = descriptor
    }
    deinit { Darwin.close(fd) }

    static func create() throws -> RecoveryJournal {
        var root = LocalFiles.recovery
        try LocalFiles.prepare(root)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try? root.setResourceValues(flags)
        let folder = root.appendingPathComponent(UUID().uuidString)
        try LocalFiles.prepare(folder)
        guard let journal = try RecoveryJournal(folder) else { throw CocoaError(.fileWriteUnknown) }
        return journal
    }

    // First finish a new immutable PDF, then atomically switch the manifest.
    // Further keystrokes update only the small manifest until the PDF changes.
    func checkpoint(_ pdf: PDFDocument, draft: PendingEdit?, pdfChanged: Bool) throws {
        let old = revision
        let id: UUID
        if let old = old, !pdfChanged {
            id = old
        } else {
            guard let bytes = pdf.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
            id = UUID()
            try LocalFiles.write(bytes, to: pdfURL(id))
        }
        do {
            let state = State(revision: id, timestamp: Date(), draft: draft)
            let bytes = try PropertyListEncoder().encode(state)
            try LocalFiles.write(bytes, to: manifest)
        } catch {
            if old != id { try? FileManager.default.removeItem(at: pdfURL(id)) }
            throw error
        }
        revision = id
        if let old = old, old != id {
            do { try FileManager.default.removeItem(at: pdfURL(old)) }
            catch { Diagnostics.shared.failure(.recoveryCleanup, error) }
        }
    }

    static func available() throws -> [(RecoveryJournal, State)] {
        let fm = FileManager.default
        let root = LocalFiles.recovery
        if !fm.fileExists(atPath: root.path) { return [] }
        try LocalFiles.prepare(root)
        var items: [(RecoveryJournal, State)] = []
        for folder in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            where UUID(uuidString: folder.lastPathComponent) != nil {
            do {
                guard let slot = try RecoveryJournal(folder) else { continue }
                let state = try PropertyListDecoder().decode(State.self, from: Data(contentsOf: slot.manifest))
                slot.revision = state.revision
                items.append((slot, state))
            } catch {
                // A damaged entry must not block recovery of the next document.
                Diagnostics.shared.failure(.recoveryRead, error)
            }
        }
        return items.sorted { $0.1.timestamp > $1.1.timestamp }
    }

    func readPDF(_ state: State) throws -> PDFDocument {
        let bytes = try Data(contentsOf: pdfURL(state.revision))
        guard let pdf = PDFDocument(data: bytes), !pdf.isEncrypted, pdf.pageCount > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return pdf
    }

    func discard() {
        do { try FileManager.default.removeItem(at: folder) }
        catch { Diagnostics.shared.failure(.recoveryCleanup, error) }
    }
}

extension Document {
    func checkpoint(pdfChanged: Bool = false) {
        if pdfChanged { needsPDFSnapshot = true }
        do {
            if recovery == nil { recovery = try RecoveryJournal.create() }
            try recovery?.checkpoint(pdf, draft: view.pendingEdit, pdfChanged: needsPDFSnapshot)
            needsPDFSnapshot = false
            recoveryWarning = false
        } catch {
            Diagnostics.shared.failure(.recoveryWrite, error)
            if !recoveryWarning, let window = windowControllers.first?.window, window.isVisible {
                recoveryWarning = true
                let alert = NSAlert()
                alert.messageText = "Folio couldn’t update the recovery copy"
                alert.informativeText = "Save your work now. Check available disk space and folder permissions."
                alert.beginSheetModal(for: window)
            }
        }
    }

    func clearRecovery() {
        recovery?.discard()
        recovery = nil
        needsPDFSnapshot = false
        appliedChanges = false
    }

    func cancelDraft() {
        if appliedChanges { checkpoint() } else { clearRecovery() }
    }

    static func restore(_ journal: RecoveryJournal, _ state: RecoveryJournal.State) throws -> Document {
        let pdf = try journal.readPDF(state)
        let controller = NSDocumentController.shared
        guard let doc = try controller.makeUntitledDocument(ofType: "com.adobe.pdf") as? Document else {
            throw CocoaError(.fileReadUnknown)
        }
        doc.pdf = pdf
        doc.recovery = journal
        doc.appliedChanges = true
        controller.addDocument(doc)
        doc.makeWindowControllers()
        doc.updateChangeCount(.changeDone)
        doc.showWindows()
        Diagnostics.shared.record(.recoveryRestored)
        if let draft = state.draft {
            do { try doc.view.restoreDraft(draft) }
            catch {
                Diagnostics.shared.failure(.restoreDraftFailed, error)
                if LocalFiles.testing { throw error }
                let alert = NSAlert()
                alert.messageText = "Recovered the PDF but couldn’t reopen the pending edit"
                alert.informativeText = "The last applied version is open as an untitled copy."
                if let text = draft.text {
                    alert.informativeText += " Copy your pending text below before continuing."
                    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 350, height: 120))
                    scroll.hasVerticalScroller = true
                    let field = NSTextView(frame: scroll.bounds)
                    field.isEditable = false
                    field.string = text
                    scroll.documentView = field
                    alert.accessoryView = scroll
                }
                alert.runModal()
            }
        }
        return doc
    }

    static func offerRecovery() {
        do {
            for (journal, state) in try RecoveryJournal.available() {
                Diagnostics.shared.record(.recoveryFound)
                let alert = NSAlert()
                alert.messageText = "Recover unsaved changes?"
                let date = state.timestamp.formatted(date: .abbreviated, time: .standard)
                alert.informativeText = "Folio saved a local copy on \(date). Recover opens an untitled copy and leaves the original untouched. Later keeps the copy for the next launch."
                alert.addButton(withTitle: "Recover")
                alert.addButton(withTitle: "Later").keyEquivalent = "\u{1b}"
                alert.addButton(withTitle: "Discard…")
                switch alert.runModal() {
                case .alertFirstButtonReturn:
                    do { _ = try restore(journal, state) }
                    catch {
                        Diagnostics.shared.failure(.recoveryRead, error)
                        NSAlert(error: error).runModal()
                    }
                case .alertThirdButtonReturn:
                    let confirm = NSAlert()
                    confirm.messageText = "Permanently discard this recovery copy?"
                    confirm.addButton(withTitle: "Keep")
                    confirm.addButton(withTitle: "Discard").hasDestructiveAction = true
                    if confirm.runModal() == .alertSecondButtonReturn {
                        journal.discard()
                        Diagnostics.shared.record(.recoveryDiscarded)
                    }
                default: break
                }
            }
        } catch { Diagnostics.shared.failure(.recoveryRead, error) }
    }
}

extension Canvas {
    var pendingEdit: PendingEdit? {
        guard dirty, let action = query["mode"] as? String,
              let kind = PendingEdit.Kind(rawValue: action), let page = query["page"] as? Int,
              let x = query["x"] as? CGFloat, let y = query["y"] as? CGFloat else { return nil }
        return PendingEdit(kind: kind, page: page, x: x, y: y, rect: rect,
                           text: editor?.string, size: size, fallback: fallback.state == .on, format:style, angle:textAngle, path:vectorMode ? PathDraft(query) : nil)
    }

    func restoreDraft(_ draft: PendingEdit) throws {
        guard let pdf = document, draft.page >= 0, draft.page < pdf.pageCount,
              let page = pdf.page(at: draft.page), let bytes = pdf.dataRepresentation(),
              !draft.rect.isEmpty, draft.size.isFinite, draft.size > 0 else { throw CocoaError(.fileReadCorruptFile) }
        var request: [String: Any] = ["mode": draft.kind.rawValue, "page": draft.page, "x": CGFloat(draft.x), "y": CGFloat(draft.y)]
        draft.path?.restore(&request)
        tools.selectItem(withTitle: draft.kind.rawValue)
        go(to:page)
        if draft.kind == .add {
            beginText(on:page,point:CGPoint(x:draft.x,y:draft.y))
            // Drafts made before rotated-sheet editing used raw page axes.
            info["angle"] = draft.angle ?? 0
            query["angle"] = draft.angle ?? 0
            rect = draft.rect
        } else {
            let response = try engine(bytes, request)
            guard let object = try JSONSerialization.jsonObject(with: response) as? [String: Any],
                  object["rect"] != nil else { throw CocoaError(.fileReadCorruptFile) }
            query = request
            info = object
            pageRef = page
            rect = draft.rect
            if draft.kind == .paths {presentVectors()} else {presentBox()}
        }
        if let saved = draft.format, (0...3).contains(saved.alignment), (0.9...4).contains(saved.leading) { style = saved }
        size = draft.size
        fallback.state = draft.fallback ? .on : .off
        if let text = draft.text { editor?.string = text }
        dirty = true
        owner?.space?.inspector.sync()
        layoutBox()
    }
}
