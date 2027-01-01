import AppKit
import UniformTypeIdentifiers

enum LocalFiles {
    // Test processes use throwaway directories and never inspect real recovery data.
    static let testing = CommandLine.arguments.contains("--window-test") ||
        CommandLine.arguments.contains("--support-test")
    static let testID = UUID(uuidString: ProcessInfo.processInfo.environment["FOLIO_TEST_ID"] ?? "") ?? UUID()
    static let library: URL = testing
        ? FileManager.default.temporaryDirectory.appendingPathComponent("FolioTests-" + testID.uuidString)
        : FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
    static let logs = library.appendingPathComponent("Logs/Folio")
    static let recovery = library.appendingPathComponent("Application Support/Folio/Recovery")

    static func prepare(_ directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let attributes = try fm.attributesOfItem(atPath: directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
        else { throw CocoaError(.fileWriteNoPermission) }
        if (attributes[.posixPermissions] as? NSNumber)?.intValue != 0o700 {
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
    }

    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

// Only enumerated events, dates and numbers are accepted. Never append strings
// from an exception, an editing request, an OS log or a crash report.
final class Diagnostics {
    enum Event: String, Codable {
        case started, stopped, opened, saved, renameFailed, openFailed, saveFailed, invalidPDF, encryptedPDF
        case serializationFailed, undoFailed, insertFailed, imageFailed, inlineEditFailed
        case engineLaunch, engineIO, engineExit, engineSignal, engineResponse, engineRejected
        case recoveryFound, recoveryRestored, recoveryDiscarded, recoveryRead, recoveryWrite
        case recoveryCleanup, restoreDraftFailed, exportFailed, browserFailed
    }
    enum Detail: String, Codable {
        case cocoa, posix, other, noTextHit, noImageHit, unsupportedFont, overlap
        case editOutsidePage, unsupportedOrientation, invalidSize, redactions, invalidData
        case unexpected, malformedResponse
    }
    struct Entry: Codable {
        let timestamp: Date
        let event: Event
        let detail: Detail?
        let code: Int?
    }
    private struct Report: Encodable {
        let generatedAt: Date
        let folio: String
        let build: String
        let macOS: String
        let architecture: String
        let events: [Entry]
    }

    static let shared = Diagnostics()
    static let maximumCount = 400
    private let lock = NSLock()
    private let file = LocalFiles.logs.appendingPathComponent("Events.json")
    private var recent: [Entry] = []
    private let encoder = JSONEncoder()

    private init() {
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: file),
           let entries = try? decoder.decode([Entry].self, from: data) {
            recent = Self.prune(entries)
        }
    }

    static func prune(_ entries: [Entry]) -> [Entry] {
        let cutoff = Date().addingTimeInterval(-14 * 86400)
        return entries.suffix(maximumCount).filter { $0.timestamp > cutoff }
    }

    func record(_ event: Event, _ detail: Detail? = nil, code: Int? = nil) {
        lock.lock()
        defer { lock.unlock() }
        recent.append(Entry(timestamp: Date(), event: event, detail: detail, code: code))
        recent = Self.prune(recent)
        do {
            try LocalFiles.prepare(LocalFiles.logs)
            try LocalFiles.write(encoder.encode(recent), to: file)
        } catch {
            // An unavailable log directory must not stop the user saving their PDF.
            // The in-memory buffer remains exportable.
        }
    }

    func failure(_ event: Event, _ error: Error) {
        let error = error as NSError
        switch error.domain {
        case NSCocoaErrorDomain: record(event, .cocoa, code: error.code)
        case NSPOSIXErrorDomain: record(event, .posix, code: error.code)
        default: record(event, .other)
        }
    }

    func report() throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        let bundle = Bundle.main
        let v = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        return try encoder.encode(Report(generatedAt: Date(),
            folio: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development",
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            macOS: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)",
            architecture: architecture, events: Self.prune(recent)))
    }

    func export(to destination: URL) throws {
        try LocalFiles.write(report(), to: destination)
    }
}

extension Delegate {
    static let issueURL = URL(string: "https://github.com/voidwarlock-04/Folio/issues/new")!

    func addHelp(to menu: NSMenu) {
        let help = NSMenu(title: "Help")
        menu.addItem(withTitle: "Help", action: nil, keyEquivalent: "").submenu = help
        help.addItem(withTitle: "Export Diagnostics…", action: #selector(exportDiagnostics), keyEquivalent: "").target = self
        help.addItem(withTitle: "Report a Bug", action: #selector(reportBug), keyEquivalent: "").target = self
        NSApp.helpMenu = help
    }

    @objc func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.title = "Export Diagnostics"
        panel.message = "Save a local JSON file with Folio and macOS versions, processor type, event times and error codes. Document names, paths, contents and recovery copies are excluded. Nothing is sent automatically."
        panel.nameFieldStringValue = "Folio-Diagnostics.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try Diagnostics.shared.export(to: url) }
        catch {
            Diagnostics.shared.failure(.exportFailed, error)
            NSAlert(error: error).runModal()
        }
    }

    @objc func reportBug() {
        if !NSWorkspace.shared.open(Self.issueURL) {
            Diagnostics.shared.record(.browserFailed)
            let alert = NSAlert()
            alert.messageText = "Couldn’t open GitHub Issues"
            alert.informativeText = Self.issueURL.absoluteString
            alert.runModal()
        }
    }
}
