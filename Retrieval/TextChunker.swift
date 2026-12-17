import Foundation

struct TextChunk: Sendable, Equatable {
    var index: Int
    var page: Int?
    var text: String
}

enum TextChunker {
    /// Page-aware: a chunk never crosses a page boundary, so page citations stay exact.
    static func chunk(_ doc: ExtractedDocument, maxChars: Int = 900, overlap: Int = 120) -> [TextChunk] {
        var out: [TextChunk] = []
        for page in doc.pages {
            for piece in split(normalize(page.text), maxChars: maxChars, overlap: overlap) {
                out.append(TextChunk(index: out.count, page: page.number, text: piece))
            }
        }
        return out
    }
    static func normalize(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: #"[ \t\u{00A0}]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\n\s*\n+"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func split(_ text: String, maxChars: Int, overlap: Int) -> [String] {
        precondition(overlap < maxChars / 2)
        let chars = Array(text)
        guard !chars.isEmpty else { return [] }
        var out: [String] = [], start = 0
        while start < chars.count {
            var end = min(start + maxChars, chars.count)
            if end < chars.count {
                let floor = start + maxChars / 2
                if let cut = (floor..<end).last(where: { chars[$0] == "\n" }) ?? (floor..<end).last(where: { ".!?".contains(chars[$0]) }) ?? (floor..<end).last(where: { chars[$0] == " " }) { end = cut + 1 }
            }
            let piece = String(chars[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { out.append(piece) }
            if end == chars.count { break }
            start = max(end - overlap, start + 1)
        }
        return out
    }
}
