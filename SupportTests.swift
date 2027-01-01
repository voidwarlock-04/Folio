import AppKit
import PDFKit

enum SupportTests {
    static let secret = "SyntheticSecret123"
    static let fm = FileManager.default

    static func run() throws {
        precondition(LocalFiles.testing)
        if CommandLine.arguments.contains("--write-fixture") {
            try writeFixture()
            // Simulate loss of the process. No close, autosave or termination callbacks.
            _exit(0)
        }
        defer { try? fm.removeItem(at: LocalFiles.library) }
        let help = NSApp.mainMenu?.item(withTitle: "Help")?.submenu
        precondition(help?.item(withTitle: "Export Diagnostics…")?.action == #selector(Delegate.exportDiagnostics))
        precondition(help?.item(withTitle: "Report a Bug")?.action == #selector(Delegate.reportBug))
        precondition(Delegate.issueURL.absoluteString == "https://github.com/voidwarlock-04/Folio/issues/new")
        let worker = Process()
        worker.executableURL = Bundle.main.executableURL
        worker.arguments = ["--support-test", "--write-fixture"]
        var env = ProcessInfo.processInfo.environment
        env["FOLIO_TEST_ID"] = LocalFiles.testID.uuidString
        worker.environment = env
        try worker.run()
        worker.waitUntilExit()
        precondition(worker.terminationStatus == 0)

        let items = try RecoveryJournal.available()
        precondition(items.count == 2)
        let active = try RecoveryJournal.available()
        precondition(active.isEmpty, "Must skip live sessions")
        for (journal, state) in items {
            let mode = try fm.attributesOfItem(atPath: journal.folder.path)[.posixPermissions] as! NSNumber
            precondition(mode.intValue == 0o700)
            let doc = try Document.restore(journal, state)
            precondition(doc.fileURL == nil && doc.isDocumentEdited)
            if state.draft != nil {
                precondition(doc.view.dirty && doc.view.editor?.string == secret)
                doc.view.cancelEdit()
                precondition(!doc.view.dirty)
            } else {
                precondition(doc.pdf.pageCount == 2 && doc.pdf.page(at: 0)?.rotation == 90)
                precondition(doc.pdf.page(at: 0)?.annotations.first?.contents == secret)
                let url = LocalFiles.library.appendingPathComponent(secret + ".pdf")
                var finished = false
                doc.save(to: url, ofType: "com.adobe.pdf", for: .saveAsOperation) { error in
                    precondition(error == nil)
                    finished = true
                }
                let deadline = Date().addingTimeInterval(8)
                while !finished && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
                precondition(finished && doc.recovery == nil && PDFDocument(url: url)?.pageCount == 2)
                let ui = doc.space!
                let taken = LocalFiles.library.appendingPathComponent("taken.pdf")
                try Data("Keep this".utf8).write(to:taken)
                let renamed = LocalFiles.library.appendingPathComponent("Revised.pdf")
                doc.updateChangeCount(.changeDone)
                ui.titleLabel.performClick(nil)
                let panel = ui.renamer
                precondition(panel.name.stringValue == secret)
                panel.name.stringValue = "../bad"
                panel.apply()
                precondition(doc.fileURL == url)
                panel.name.stringValue = "taken.pdf"
                panel.apply()
                precondition(doc.fileURL == url && (try? String(contentsOf:taken,encoding:.utf8)) == "Keep this")
                panel.name.stringValue = "Revised.pdf"
                panel.apply()
                let timeout = Date().addingTimeInterval(8)
                while doc.fileURL != renamed && Date() < timeout {RunLoop.current.run(until:Date().addingTimeInterval(0.05))}
                precondition(doc.fileURL == renamed && !fm.fileExists(atPath:url.path))
                precondition(ui.titleLabel.title == doc.displayName && doc.isDocumentEdited)
                precondition(PDFDocument(url:renamed)?.pageCount == 2)
                print("Title rename, duplicate and invalid name protection, and unsaved state passed")
            }
            doc.close()
            precondition(!fm.fileExists(atPath: journal.folder.path))
        }
        print("Recovery passed for two interrupted documents, pending text, save and close")

        let log = Diagnostics.shared
        let report = LocalFiles.library.appendingPathComponent("export.json")
        try log.export(to: report)
        for url in [report, LocalFiles.logs.appendingPathComponent("Events.json")] {
            let text = try String(contentsOf: url, encoding: .utf8)
            for word in [secret, "/Users/", "userInfo", "localizedDescription", ".pdf", "%PDF", "State.plist"] {
                precondition(!text.contains(word))
            }
            precondition(text.contains("timestamp") && text.contains("saveFailed") && text.contains("513"))
            precondition(text.contains("engineRejected") && text.contains("noTextHit"))
            let mode = try fm.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber
            precondition(mode.intValue == 0o600)
        }
        let old = Diagnostics.Entry(timestamp: .distantPast, event: .started, detail: nil, code: nil)
        let fresh = Diagnostics.Entry(timestamp: Date(), event: .started, detail: nil, code: nil)
        precondition(Diagnostics.prune([old]).isEmpty)
        precondition(Diagnostics.prune(Array(repeating: fresh, count: 410)).count == 400)
        print("Help menu, local log, export privacy, permissions and retention passed")
    }

    private static func writeFixture() throws {
        let doc = Document()
        doc.makeWindowControllers()
        label(secret, on: doc.pdf.page(at: 0)!, at: CGPoint(x: 45, y: 160))
        doc.rotateCurrent()
        doc.addBlank()
        precondition(doc.recovery != nil)
        let log = Diagnostics.shared
        let error = NSError(domain: NSCocoaErrorDomain, code: 513,
            userInfo: [NSLocalizedDescriptionKey: secret, NSFilePathErrorKey: "/Users/" + secret + ".pdf"])
        log.failure(.saveFailed, error)
        log.failure(.openFailed, NSError(domain: secret, code: 1))
        do {
            _ = try engine(doc.pdf.dataRepresentation()!, ["page": 0, "x": 1, "y": 1, "mode": "Edit Text"])
            preconditionFailure("Expected rejection for empty area")
        } catch is Problem { }

        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 400, height: 600)
        let ctx = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &bounds, nil)!
        ctx.beginPDFPage(nil)
        ctx.textPosition = CGPoint(x: 40, y: 540)
        let line = NSAttributedString(string: "Sample paragraph", attributes: [.font: NSFont(name: "Helvetica", size: 16)!])
        CTLineDraw(CTLineCreateWithAttributedString(line), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        let pending = Document()
        try pending.read(from: data as Data, ofType: "com.adobe.pdf")
        pending.makeWindowControllers()
        let draft = PendingEdit(kind: .text, page: 0, x: 44, y: 55,
                                rect: CGRect(x: 40,y: 48,width: 220,height: 20),
                                text: "First draft", size: 16, fallback: false)
        try pending.view.restoreDraft(draft)
        pending.view.editor!.selectAll(nil)
        pending.view.editor!.insertText(secret, replacementRange: pending.view.editor!.selectedRange())
        precondition(pending.recovery != nil)
        withExtendedLifetime((doc, pending)) {}
    }
}
