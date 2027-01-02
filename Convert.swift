import AppKit
import PDFKit
import UniformTypeIdentifiers
import Vision
import ImageIO

struct ExportChoice {
    let title: String
    let key: String
    let note: String
    var bitmap: Bool {["png","jpg","bmp","tiff","webp"].contains(key)}
    var individual: Bool {bitmap || key=="svg"}
    var recognizes: Bool {!individual && !key.hasSuffix("-layout")}
    func suffix(_ count:Int) -> String {
        individual && count>1 ? "zip" : String(key.split(separator:"-")[0])
    }
    static let all:[ExportChoice] = [
        .init(title:"Word · editable text (.docx)",key:"docx",note:"Rebuilds paragraphs and common images. Columns, fonts and line breaks may change."),
        .init(title:"Word · page images (.docx)",key:"docx-layout",note:"Keeps each page as a picture in Word."),
        .init(title:"Excel workbook (.xlsx)",key:"xlsx",note:"Creates one sheet per page from detected tables or aligned words. Check the result before using numbers."),
        .init(title:"PowerPoint · editable text (.pptx)",key:"pptx",note:"Places text boxes over a picture of the artwork. Recognized scan text goes in speaker notes."),
        .init(title:"PowerPoint · page images (.pptx)",key:"pptx-layout",note:"Places one complete page on each slide."),
        .init(title:"Comma-separated values (.csv)",key:"csv",note:"Exports tables or aligned text. A blank row separates pages."),
        .init(title:"Rich text (.rtf)",key:"rtf",note:"Editable text with page breaks and basic formatting."),
        .init(title:"Plain text (.txt)",key:"txt",note:"UTF-8 text in estimated reading order."),
        .init(title:"Web page (.html)",key:"html",note:"One offline file with page images and expandable text."),
        .init(title:"XML text (.xml)",key:"xml",note:"A text element for each selected page."),
        .init(title:"PNG image",key:"png",note:"Lossless color. Recommended for drawings."),
        .init(title:"JPEG image",key:"jpg",note:"Compact images for photos."),
        .init(title:"TIFF image",key:"tiff",note:"Uncompressed RGB images."),
        .init(title:"BMP image",key:"bmp",note:"Uncompressed Windows bitmaps."),
        .init(title:"WebP image",key:"webp",note:"Compact images for the web."),
        .init(title:"SVG vector artwork",key:"svg",note:"Exports page graphics with text converted to paths.")
    ]
}

enum FileConversion {
    static let inputs = "pdf doc docx xlsx pptx xls ppt odt ods odp csv tsv rtf rtfd txt md log html htm xhtml xml json yml yaml tex sql js css swift py jpg jpeg png heic heif tif tiff webp bmp gif jp2 svg xps oxps epub mobi fb2 cbz".split(separator:" ").map(String.init)
    static let officeURL = ["/Applications/LibreOffice.app/Contents/MacOS/soffice",
                            NSHomeDirectory()+"/Applications/LibreOffice.app/Contents/MacOS/soffice"]
        .first {FileManager.default.isExecutableFile(atPath:$0)}

    static func pages(_ value:String,count:Int) throws -> [Int] {
        let val = value.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:"–",with:"-")
        if val.isEmpty {return Array(0..<count)}
        var list = [Int](), seen = Set<Int>()
        for section in val.components(separatedBy:",") {
            let pair = section.components(separatedBy:"-").map{$0.trimmingCharacters(in:.whitespaces)}
            guard (1...2).contains(pair.count), let a = Int(pair[0]),let b = Int(pair.last!),
                  a>=1,b>=a,b<=count else {
                throw Problem(message:"Use page numbers from 1 to \(count) or leave the field blank for all pages.")
            }
            for n in a...b where seen.insert(n-1).inserted {list.append(n-1)}
        }
        return list
    }

    static func typeset(_ data:Data, ext:String) throws -> Data {
        let type:NSAttributedString.DocumentType = ext=="doc" ? .docFormat : ext=="rtfd" ? .rtfd : .rtf
        let content = try NSAttributedString(data:data,options:[.documentType:type],documentAttributes:nil)
        guard content.length>0 else {throw Problem(message:"There is no text to convert.")}
        let frames = CTFramesetterCreateWithAttributedString(content)
        let result = NSMutableData()
        var bounds = CGRect(x:0,y:0,width:595,height:842)
        guard let sink = CGDataConsumer(data:result),let context = CGContext(consumer:sink,mediaBox:&bounds,nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var first = 0
        let path = CGPath(rect:bounds.insetBy(dx:42,dy:42),transform:nil)
        while first<content.length {
            let frame = CTFramesetterCreateFrame(frames,CFRange(location:first,length:0),path,nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            guard visible.length>0 else {throw Problem(message:"This document requires the original app’s print layout.")}
            context.beginPDFPage(nil)
            context.textMatrix = .identity
            CTFrameDraw(frame,context)
            context.endPDFPage()
            first += visible.length
        }
        context.closePDF()
        return result as Data
    }

    static func legacyOffice(_ data:Data,ext:String) throws -> Data {
        guard let exe = officeURL else {
            throw Problem(message:"Legacy Excel and PowerPoint import requires LibreOffice in Applications. You can also print to Folio from the source app or save as XLSX or PPTX.")
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("FolioConvert-"+UUID().uuidString)
        try LocalFiles.prepare(root)
        defer {try? fm.removeItem(at:root)}
        let source = root.appendingPathComponent("Input."+ext)
        try data.write(to:source,options:.atomic)
        let profile = root.appendingPathComponent("Profile")
        let job = Process()
        job.executableURL = URL(fileURLWithPath:exe)
        job.arguments = ["-env:UserInstallation="+profile.absoluteString,"--headless","--norestore","--nodefault","--convert-to","pdf","--outdir",root.path,source.path]
        job.standardOutput = FileHandle.nullDevice
        job.standardError = FileHandle.nullDevice
        try job.run()
        let deadline = Date().addingTimeInterval(120)
        while job.isRunning && Date()<deadline {Thread.sleep(forTimeInterval:0.1)}
        if job.isRunning {job.terminate();throw Problem(message:"The Office conversion timed out.")}
        guard job.terminationStatus==0,let pdf = try? Data(contentsOf:root.appendingPathComponent("Input.pdf")) else {
            throw Problem(message:"LibreOffice couldn’t convert this file. Try Print from the source app.")
        }
        return pdf
    }

    static func input(_ url:URL,office:Bool) throws -> Data {
        let ext = url.pathExtension.lowercased()
        guard inputs.contains(ext) else {throw Problem(message:"Use Print to Folio from the app that opens this format.")}
        if ext=="rtfd" {
            guard let archive = try FileWrapper(url:url,options:[]).serializedRepresentation else {throw CocoaError(.fileReadCorruptFile)}
            return try typeset(archive,ext:ext)
        }
        let bytes = try Data(contentsOf:url,options:.mappedIfSafe)
        guard bytes.count<=480*1024*1024 else {throw Problem(message:"Choose a source smaller than 480 MB.")}
        if ext=="pdf" {return bytes}
        if ["xls","ppt"].contains(ext) || (office && ["doc","docx","xlsx","pptx","odt","ods","odp"].contains(ext)) {
            return try legacyOffice(bytes,ext:ext)
        }
        if ["doc","rtf"].contains(ext) {return try typeset(bytes,ext:ext)}
        if ["heic","heif"].contains(ext) {
            guard let source = CGImageSourceCreateWithData(bytes as CFData,nil),
                  let frame = CGImageSourceCreateThumbnailAtIndex(source,0,
                    [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
                     kCGImageSourceThumbnailMaxPixelSize:12000] as CFDictionary),
                  let png = NSBitmapImageRep(cgImage:frame).representation(using:.png,properties:[:]) else {throw CocoaError(.fileReadCorruptFile)}
            return try engine(png,["mode":"Create PDF","format":"png"])
        }
        return try engine(bytes,["mode":"Create PDF","format":ext])
    }

    static func combine(_ urls:[URL],office:Bool) throws -> Data {
        // PDFKit can discard a font's ToUnicode map when copying pages
        // between documents. Merge original streams and resources together.
        var combined = Data(), lengths = [Int]()
        for url in urls {
            let data = try input(url,office:office)
            guard let doc = PDFDocument(data:data),doc.pageCount>0,!doc.isEncrypted else {
                throw Problem(message:"A converted document is empty, damaged or locked.")
            }
            if urls.count==1 {return data}
            guard combined.count + data.count <= 480*1024*1024 else {
                throw Problem(message:"Choose a smaller batch of documents.")
            }
            combined.append(data)
            lengths.append(data.count)
        }
        return try engine(combined,["mode":"Create PDF","format":"pdfs","lengths":lengths])
    }

    static func recognize(_ data:Data,pages:[Int]) throws -> [String:String] {
        guard let doc = PDFDocument(data:data) else {throw CocoaError(.fileReadCorruptFile)}
        var found = [String:String]()
        for i in pages {
            try autoreleasepool {
                guard let page = doc.page(at:i), (page.string ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return}
                let box = page.bounds(for:.cropBox)
                let scale = min(3,3200/max(1,max(box.width,box.height)))
                let size = NSSize(width:box.width*scale,height:box.height*scale)
                guard let image = page.thumbnail(of:size,for:.cropBox).cgImage(forProposedRect:nil,context:nil,hints:nil) else {return}
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                request.automaticallyDetectsLanguage = true
                try VNImageRequestHandler(cgImage:image,options:[:]).perform([request])
                let lines = (request.results ?? []).compactMap{$0.topCandidates(1).first?.string}
                if !lines.isEmpty {found[String(i)] = lines.joined(separator:"\n")}
            }
        }
        return found
    }

    static func export(_ bytes:Data,as choice:ExportChoice,pages:[Int],ocr:Bool,dpi:Int) throws -> Data {
        var query:[String:Any] = ["mode":"Export PDF","format":choice.key,"pages":pages,"dpi":dpi]
        if ocr && choice.recognizes {query["ocr"] = try recognize(bytes,pages:pages)}
        return try engine(bytes,query)
    }

    // Writes happen only after conversion succeeds. Cancelling discards
    // the in-memory result, including work already running in the helper.
    static func perform(_ title:String,task:@escaping () throws -> Data,complete:@escaping (Data)throws->Void) {
        let progress = NSAlert()
        progress.messageText = title
        progress.informativeText = "Folio is processing the document on this Mac."
        progress.addButton(withTitle:"Cancel")
        let bar = NSProgressIndicator(frame:CGRect(x:0,y:0,width:300,height:16))
        bar.isIndeterminate = true
        bar.style = .bar
        progress.accessoryView = bar
        bar.startAnimation(nil)
        var finished: Result<Data,Error>?
        let window = progress.window
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result {try task()}
            DispatchQueue.main.async {
                guard NSApp.modalWindow === window else {return}
                finished = result
                NSApp.stopModal()
            }
        }
        _ = progress.runModal()
        window.orderOut(nil)
        guard let result = finished else {return}
        do {try complete(result.get())}
        catch {NSAlert(error:error).runModal()}
    }
}

final class ExportOptions:NSObject {
    let menu = NSPopUpButton()
    let selection = NSTextField()
    let resolution = NSPopUpButton()
    let recognize = NSButton(checkboxWithTitle:"Recognize text on scanned pages",target:nil,action:nil)
    let note = NSTextField(wrappingLabelWithString:"")
    let body = NSView(frame:CGRect(x:0,y:0,width:370,height:180))
    var choice:ExportChoice {ExportChoice.all[menu.indexOfSelectedItem]}
    init(count:Int) {
        super.init()
        menu.addItems(withTitles:ExportChoice.all.map(\.title))
        menu.target = self
        menu.action = #selector(update)
        menu.frame = CGRect(x:0,y:148,width:370,height:28)
        let label = NSTextField(labelWithString:"Pages")
        label.frame = CGRect(x:3,y:111,width:60,height:20)
        selection.placeholderString = "All \(count) pages  ·  e.g. 1–3, 7"
        selection.frame = CGRect(x:65,y:108,width:302,height:25)
        selection.setAccessibilityLabel("Page range")
        recognize.state = .on
        recognize.frame = CGRect(x:2,y:70,width:364,height:24)
        resolution.addItems(withTitles:["72 dpi","144 dpi","300 dpi"])
        resolution.selectItem(at:1)
        resolution.frame = CGRect(x:0,y:68,width:150,height:28)
        note.font = NSFont.systemFont(ofSize:12)
        note.textColor = .secondaryLabelColor
        note.frame = CGRect(x:3,y:0,width:360,height:58)
        for control in [label,menu,selection,resolution,recognize,note] as [NSView] {body.addSubview(control)}
        update()
    }
    @objc func update() {
        recognize.isHidden = !choice.recognizes
        resolution.isHidden = !choice.bitmap
        note.stringValue = choice.note + (choice.individual ? " Multiple pages export as a ZIP." : "")
            + (choice.bitmap ? " Large sheets are capped at 40 megapixels." : "")
    }
}

extension Workspace {
    @objc func conversionMenu(_ sender:Any?) {
        let menu = NSMenu()
        menu.addItem(withTitle:"Create PDF from Files…",action:#selector(Delegate.createFromFiles(_:)),keyEquivalent:"").target = NSApp.delegate
        menu.addItem(withTitle:"Export PDF…",action:#selector(Document.exportConverted(_:)),keyEquivalent:"").target = owner
        menu.addItem(.separator())
        menu.addItem(withTitle:"Print to Folio Setup…",action:#selector(Delegate.printWorkflow(_:)),keyEquivalent:"").target = NSApp.delegate
        menu.popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil)
    }
}

extension Delegate {
    @objc func createFromFiles(_ sender:Any?) {
        let panel = NSOpenPanel()
        panel.title = "Create PDF from Files"
        panel.message = "Choose one or more documents to open as a new PDF. For complex layouts, use Print from the original app."
        panel.prompt = "Create PDF"
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = FileConversion.inputs.compactMap{UTType(filenameExtension:$0)}
        let office = NSButton(checkboxWithTitle:"Use installed LibreOffice for Office layouts",target:nil,action:nil)
        if FileConversion.officeURL != nil {panel.accessoryView = office}
        guard panel.runModal() == .OK,!panel.urls.isEmpty else {return}
        let urls = panel.urls, useOffice = office.state == .on
        FileConversion.perform("Creating PDF…",task:{try FileConversion.combine(urls,office:useOffice)}) {data in
            let controller = NSDocumentController.shared
            let doc = try controller.makeUntitledDocument(ofType:"com.adobe.pdf") as! Document
            try doc.read(from:data,ofType:"com.adobe.pdf")
            controller.addDocument(doc)
            doc.makeWindowControllers()
            doc.updateChangeCount(.changeDone)
            doc.showWindows()
            doc.appliedChanges = true
            doc.checkpoint(pdfChanged:true)
        }
    }

    @objc func printWorkflow(_ sender:Any?) {
        do {
            let fm = FileManager.default
            let folder = LocalFiles.library.appendingPathComponent("PDF Services",isDirectory:true)
            let alias = folder.appendingPathComponent("Open in Folio")
            let exists = fm.fileExists(atPath:alias.path)
            if exists {
                let target = try URL(resolvingAliasFileAt:alias,options:[.withoutUI,.withoutMounting])
                guard target.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL else {
                    throw Problem(message:"An item named Open in Folio already exists in PDF Services. It was left untouched.")
                }
            }
            let alert = NSAlert()
            alert.messageText = exists ? "Remove Open in Folio?" : "Add Folio to the Print menu?"
            alert.informativeText = exists ? "Removes the shortcut from your PDF Services folder." :
                "Add a shortcut to your PDF Services folder. In any app with the Mac print dialog, choose File → Print → PDF → Open in Folio. Use Save As to keep the PDF."
            alert.addButton(withTitle:exists ? "Remove Shortcut" : "Add Shortcut")
            alert.addButton(withTitle:"Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else {return}
            if exists {try fm.removeItem(at:alias)}
            else {
                try fm.createDirectory(at:folder,withIntermediateDirectories:true)
                let data = try Bundle.main.bundleURL.bookmarkData(options:.suitableForBookmarkFile,includingResourceValuesForKeys:nil,relativeTo:nil)
                try URL.writeBookmarkData(data,to:alias)
            }
        } catch {NSAlert(error:error).runModal()}
    }
}

extension Document {
    @objc func exportConverted(_ sender:Any?) {
        guard space?.finish() == true else {return}
        let choices = ExportOptions(count:pdf.pageCount)
        let prompt = NSAlert()
        prompt.messageText = "Export PDF"
        prompt.accessoryView = choices.body
        prompt.addButton(withTitle:"Continue")
        prompt.addButton(withTitle:"Cancel")
        var selected = [Int]()
        while selected.isEmpty {
            guard prompt.runModal() == .alertFirstButtonReturn else {return}
            do {selected = try FileConversion.pages(choices.selection.stringValue,count:pdf.pageCount)}
            catch {NSAlert(error:error).runModal()}
        }
        let choice = choices.choice, suffix = choice.suffix(selected.count)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension:suffix) ?? .data]
        panel.nameFieldStringValue = (fileURL?.deletingPathExtension().lastPathComponent ?? "Folio Export")+"."+suffix
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK,let url = panel.url else {return}
        guard url.standardizedFileURL != fileURL?.standardizedFileURL,let source = pdf.dataRepresentation() else {
            NSAlert(error:Problem(message:"Choose a new name for the exported copy.")).runModal()
            return
        }
        let ocr = choices.recognize.state == .on,dpi = [72,144,300][choices.resolution.indexOfSelectedItem]
        FileConversion.perform("Exporting \(selected.count) page\(selected.count==1 ? "" : "s")…",task:{
            try FileConversion.export(source,as:choice,pages:selected,ocr:ocr,dpi:dpi)
        }) {result in
            try result.write(to:url,options:.atomic)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}



enum ConversionTests {
    static func run() throws {
        let folder = LocalFiles.library.appendingPathComponent("Interchange")
        try LocalFiles.prepare(folder)
        let a = folder.appendingPathComponent("First.csv"), b = folder.appendingPathComponent("Second.rtf")
        try Data("Item,Count\nPipes,32\nValves,9".utf8).write(to:a)
        try Data("{\\rtf1\\ansi Second page}".utf8).write(to:b)
        let combined = try FileConversion.combine([a,b],office:false)
        let doc = PDFDocument(data:combined)!
        precondition(doc.pageCount==2 && doc.page(at:0)!.string!.contains("Pipes") && doc.page(at:1)!.string!.contains("Second"))
        let menu = ExportOptions(count:doc.pageCount)
        for (i,choice) in ExportChoice.all.enumerated() {
            menu.menu.selectItem(at:i)
            menu.update()
            precondition(menu.choice.key==choice.key && menu.resolution.isHidden != choice.bitmap)
            precondition(menu.recognize.isHidden != choice.recognizes)
        }
        let input = try FileConversion.pages("2, 1–2",count:2)
        precondition(input==[1,0] && (try? FileConversion.pages("0,3",count:2))==nil)
        let items = NSApp.mainMenu!.item(withTitle:"File")!.submenu!.items
        precondition(items.contains(where:{$0.action == #selector(Document.exportConverted(_:))}))
        precondition(items.contains(where:{$0.action == #selector(Delegate.createFromFiles(_:))}))
        for ext in ["docx","pptx","xlsx"] {
            let choice = ExportChoice.all.first{$0.key==ext}!
            let bytes = try FileConversion.export(combined,as:choice,pages:[0],ocr:false,dpi:72)
            let url = folder.appendingPathComponent("Test."+ext)
            try bytes.write(to:url)
            let copy = try FileConversion.input(url,office:false)
            precondition(PDFDocument(data:copy)?.string?.contains("Pipes")==true)
        }
        let image = ExportChoice.all.first{$0.key=="png"}!
        let zip = try FileConversion.export(combined,as:image,pages:input,ocr:false,dpi:72)
        precondition(zip.starts(with:Data("PK".utf8)))
        var done = false
        FileConversion.perform("Testing local conversion…",task:{combined}) {bytes in done = bytes==combined}
        precondition(done)
        print("File conversion menu, Office helper round trips, merged files, progress and image archives passed")
        if ProcessInfo.processInfo.environment["FOLIO_TEST_OCR"]=="1" {
            let source = try engine(Data("<h1>FOLIO TEST PAGE</h1><p>Document 318</p>".utf8),["mode":"Create PDF","format":"html"])
            let png = try FileConversion.export(source,as:image,pages:[0],ocr:false,dpi:144)
            let scan = try engine(png,["mode":"Create PDF","format":"png"])
            let recovered = try FileConversion.recognize(scan,pages:[0])
            precondition(recovered["0"]?.uppercased().contains("FOLIO")==true)
            print("On-device Vision reading of an image-only page passed")
        }
    }
}

