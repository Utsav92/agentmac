import AppKit
import Foundation
import PDFKit
import UniformTypeIdentifiers

struct ExtractedDocument: Sendable {
    struct Page: Sendable { var number: Int?; var text: String }
    var url: URL
    var pages: [Page]
    var warnings: [String]
    var text: String { pages.map(\.text).joined(separator: "\n\n") }
    var name: String { url.lastPathComponent }
}

enum DocumentExtractor {
    static let supported: Set<String> = ["pdf", "txt", "md", "markdown", "rtf", "csv", "tsv", "json", "html", "htm", "docx", "xlsx",
                                         "png", "jpg", "jpeg", "heic", "tiff", "gif", "webp", "swift", "py", "js", "ts", "log"]
    static let imageExts: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "gif", "webp"]
    static let maxBytes = 200 << 20

    static func extract(_ url: URL, maxPages: Int = 500) async throws -> ExtractedDocument {
        let size = (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxBytes else { throw AgentError.unsupported("\(url.lastPathComponent) is larger than 200 MB.") }
        let ext = url.pathExtension.lowercased()
        var warnings: [String] = []
        var pages: [ExtractedDocument.Page]
        switch ext {
        case "pdf":
            (pages, warnings) = try await pdf(url, maxPages: maxPages)
        case _ where imageExts.contains(ext):
            let box = try OCREngine.load(url)
            var parts = try await OCREngine.recognizeLines(box).map(\.text)
            if let d = OCREngine.describe(labels: await OCREngine.classify(box), objects: await OCREngine.detectObjects(box)) { parts.append(d) }
            pages = [.init(number: nil, text: parts.joined(separator: "\n"))]
            warnings.append("Text was read with OCR and image contents were labelled automatically; both may contain errors.")
        case "rtf", "docx":
            let type: NSAttributedString.DocumentType = ext == "rtf" ? .rtf : .officeOpenXML
            let s = try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil)
            pages = [.init(number: nil, text: s.string)]
        case "html", "htm":
            // Parsed as text: no WebKit, so no scripts run and no remote resources load.
            pages = [.init(number: nil, text: stripHTML(try readText(url)))]
        case "xlsx":
            pages = try xlsx(url)
            warnings.append("Formulas are read as stored data and are not evaluated.")
        default:
            guard supported.contains(ext) || (UTType(filenameExtension: ext)?.conforms(to: .text) ?? false) else {
                throw AgentError.unsupported("AgentMac cannot read .\(ext) files.")
            }
            pages = [.init(number: nil, text: try readText(url))]
        }
        if pages.allSatisfy({ $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            warnings.append("No text could be extracted from \(url.lastPathComponent).")
        }
        return ExtractedDocument(url: url, pages: pages, warnings: warnings)
    }

    static func readText(_ url: URL) throws -> String {
        let d = try Data(contentsOf: url)
        if let s = String(data: d, encoding: .utf8) { return s }
        var converted: NSString?
        NSString.stringEncoding(for: d, encodingOptions: nil, convertedString: &converted, usedLossyConversion: nil)
        guard let converted else { throw AgentError.failed("\(url.lastPathComponent) is not readable text.") }
        return converted as String
    }

    private static func pdf(_ url: URL, maxPages: Int) async throws -> ([ExtractedDocument.Page], [String]) {
        guard let doc = PDFDocument(url: url) else { throw AgentError.failed("\(url.lastPathComponent) is not a readable PDF.") }
        if doc.isLocked { throw AgentError.unsupported("\(url.lastPathComponent) is password protected.") }
        var pages: [ExtractedDocument.Page] = [], warnings: [String] = [], ocr: [Int] = [], failed: [Int] = []
        for i in 0..<min(doc.pageCount, maxPages) {
            try Task.checkCancellation()
            guard let p = doc.page(at: i) else { failed.append(i + 1); continue }
            var text = p.string ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 12 {
                let b = p.bounds(for: .mediaBox)
                let thumb = p.thumbnail(of: CGSize(width: b.width * 2, height: b.height * 2), for: .mediaBox)
                if let cg = thumb.cgImage(forProposedRect: nil, context: nil, hints: nil),
                   let lines = try? await OCREngine.recognizeLines(ImageBox(image: cg)), !lines.isEmpty {
                    text = lines.map(\.text).joined(separator: "\n"); ocr.append(i + 1)
                } else { failed.append(i + 1) }
            }
            pages.append(.init(number: i + 1, text: text))
        }
        if !ocr.isEmpty { warnings.append("Pages \(ocr.map(String.init).joined(separator: ", ")) were scanned and read with OCR.") }
        if !failed.isEmpty { warnings.append("No text was found on pages \(failed.map(String.init).joined(separator: ", ")).") }
        if doc.pageCount > maxPages { warnings.append("Only the first \(maxPages) of \(doc.pageCount) pages were read.") }
        return (pages, warnings)
    }

    static func stripHTML(_ html: String) -> String {
        var s = html
        for (p, r) in [(#"(?is)<(script|style)\b.*?</\1\s*>"#, " "), (#"(?i)</(p|div|h[1-6]|li|tr)>|<br\s*/?>"#, "\n"), (#"(?s)<[^>]+>"#, "")] {
            s = s.replacingOccurrences(of: p, with: r, options: .regularExpression)
        }
        for (e, c) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] { s = s.replacingOccurrences(of: e, with: c) }
        return s
    }

    private static func xlsx(_ url: URL) throws -> [ExtractedDocument.Page] {
        let zip = try ZipReader(url: url)
        var shared: [String] = []
        if let d = try zip.read("xl/sharedStrings.xml") {
            let doc = try XMLDocument(data: d, options: [])
            shared = try doc.nodes(forXPath: "//*[local-name()='si']").map { si in
                try si.nodes(forXPath: ".//*[local-name()='t']").compactMap(\.stringValue).joined()
            }
        }
        let sheets = zip.names.filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return try sheets.enumerated().map { idx, name in
            let doc = try XMLDocument(data: zip.read(name) ?? Data(), options: [])
            let rows = try doc.nodes(forXPath: "//*[local-name()='row']").map { row in
                try row.nodes(forXPath: "./*[local-name()='c']").map { c -> String in
                    let e = c as? XMLElement
                    let t = e?.attribute(forName: "t")?.stringValue
                    if t == "inlineStr" { return try c.nodes(forXPath: ".//*[local-name()='t']").compactMap(\.stringValue).joined() }
                    let v = try c.nodes(forXPath: "./*[local-name()='v']").first?.stringValue ?? ""
                    if t == "s", let i = Int(v), shared.indices.contains(i) { return shared[i] }
                    return v
                }
            }
            return .init(number: idx + 1, text: TabularExport.csv(rows))
        }
    }
}
