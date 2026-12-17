import CoreGraphics
import Foundation
import ImageIO
import NaturalLanguage
import Vision

struct OCRLine: Sendable, Identifiable, Codable {
    var id = UUID()
    var text: String
    var confidence: Float
    /// Normalised, origin top-left.
    var box: CGRect
    var uncertain: Bool { confidence < 0.5 }
}

struct DetectedObject: Sendable, Identifiable {
    var id = UUID()
    var label: String
    var confidence: Float
    /// Normalised, origin top-left.
    var box: CGRect
}

struct OCRResult: Sendable {
    var objects: [DetectedObject] = []
    var lines: [OCRLine]
    var tables: [[[String]]]
    var barcodes: [String]
    var labels: [String]
    var language: String?
    var text: String { lines.map(\.text).joined(separator: "\n") }
    func text(in region: CGRect) -> String {
        lines.filter { region.intersects($0.box) }.map(\.text).joined(separator: "\n")
    }
}

enum OCREngine {
    static func load(_ url: URL, maxSide: Int = 4096) throws -> ImageBox {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxSide] as CFDictionary)
        else { throw AgentError.failed("\(url.lastPathComponent) could not be read as an image.") }
        return ImageBox(image: img)
    }

    static func recognizeLines(_ box: ImageBox) async throws -> [OCRLine] {
        var req = RecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.automaticallyDetectsLanguage = true
        req.usesLanguageCorrection = true
        let obs = try await req.perform(on: box.image)
        let lines = obs.compactMap { o -> OCRLine? in
            guard let c = o.topCandidates(1).first else { return nil }
            let r = o.boundingBox.cgRect
            return OCRLine(text: c.string, confidence: c.confidence, box: CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height))
        }
        return readingOrder(lines)
    }

    /// Top-to-bottom, then left-to-right for lines that share a visual row.
    static func readingOrder(_ lines: [OCRLine]) -> [OCRLine] {
        let sorted = lines.sorted { $0.box.midY < $1.box.midY }
        var rows: [[OCRLine]] = []
        for l in sorted {
            if let last = rows.last?.first, abs(last.box.midY - l.box.midY) < min(last.box.height, l.box.height) * 0.6 {
                rows[rows.count - 1].append(l)
            } else { rows.append([l]) }
        }
        return rows.flatMap { $0.sorted { $0.box.minX < $1.box.minX } }
    }

    /// Scene and subject labels from Apple's built-in image classifier.
    static func classify(_ box: ImageBox) async -> [String] {
        let found = (try? await ClassifyImageRequest().perform(on: box.image)) ?? []
        return found.filter { $0.confidence > 0.3 }.prefix(8).map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
    }

    /// Located objects from Apple's built-in detectors: people, cats and dogs.
    static func detectObjects(_ box: ImageBox) async -> [DetectedObject] {
        func make(_ label: String, _ confidence: Float, _ r: CGRect) -> DetectedObject {
            DetectedObject(label: label, confidence: confidence, box: CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height))
        }
        var out: [DetectedObject] = []
        var people = DetectHumanRectanglesRequest()
        people.upperBodyOnly = false
        for o in (try? await people.perform(on: box.image)) ?? [] where o.confidence > 0.5 {
            out.append(make("person", o.confidence, o.boundingBox.cgRect))
        }
        for o in (try? await RecognizeAnimalsRequest().perform(on: box.image)) ?? [] {
            guard let l = o.labels.first, l.confidence > 0.5 else { continue }
            out.append(make(l.identifier.lowercased(), l.confidence, o.boundingBox.cgRect))
        }
        return out
    }

    /// One searchable line describing what an image shows, or nil if nothing was recognised.
    static func describe(labels: [String], objects: [DetectedObject]) -> String? {
        var parts: [String] = []
        if !labels.isEmpty { parts.append("Image content: \(labels.joined(separator: ", ")).") }
        if !objects.isEmpty {
            let counts = Dictionary(grouping: objects, by: \.label).mapValues(\.count).sorted { $0.key < $1.key }
            parts.append("Detected objects: \(counts.map { "\($0.value) \($0.key)" }.joined(separator: ", ")).")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    static func analyze(_ box: ImageBox) async throws -> OCRResult {
        let lines = try await recognizeLines(box)
        var tables: [[[String]]] = []
        if let docs = try? await RecognizeDocumentsRequest().perform(on: box.image) {
            for d in docs {
                for t in d.document.tables {
                    tables.append(t.rows.map { row in row.map { $0.content.text.transcript } })
                }
            }
        }
        let codes = (try? await DetectBarcodesRequest().perform(on: box.image))?.compactMap(\.payloadString) ?? []
        let labels = await classify(box)
        let objects = await detectObjects(box)
        let rec = NLLanguageRecognizer()
        rec.processString(lines.map(\.text).joined(separator: " "))
        return OCRResult(objects: objects, lines: lines, tables: tables, barcodes: codes, labels: labels, language: rec.dominantLanguage?.rawValue)
    }
}

enum TabularExport {
    static func csv(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { cell in
                var v = cell
                // Neutralise spreadsheet formula injection from untrusted text.
                if let f = v.first, "=+-@\t\r".contains(f), Double(v) == nil { v = "'" + v }
                return v.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : v
            }.joined(separator: ",")
        }.joined(separator: "\n") + "\n"
    }
    static func markdown(_ rows: [[String]]) -> String {
        guard let head = rows.first else { return "" }
        func line(_ r: [String]) -> String { "| " + r.map { $0.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }.joined(separator: " | ") + " |" }
        return ([line(head), "|" + String(repeating: " --- |", count: head.count)] + rows.dropFirst().map(line)).joined(separator: "\n")
    }
}
