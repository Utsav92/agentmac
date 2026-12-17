import Foundation

enum CitationManager {
    /// Numbers sources for the prompt.
    static func citations(for hits: [SearchHit]) -> [Citation] {
        hits.enumerated().map { i, h in Citation(id: i + 1, path: h.path, fileName: h.fileName, page: h.page, snippet: String(h.text.prefix(280))) }
    }
    /// Removes any [n] marker that does not correspond to a supplied source, so a model cannot invent a citation.
    static func sanitize(_ answer: String, sources: [Citation]) -> (text: String, used: [Citation]) {
        let valid = Set(sources.map(\.id))
        var used = Set<Int>(), out = "", rest = Substring(answer)
        let re = /\[(?:Source )?(\d+(?:\s*,\s*\d+)*)\]/
        while let m = rest.firstMatch(of: re) {
            out += rest[..<m.range.lowerBound]
            let ids = m.1.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter(valid.contains)
            used.formUnion(ids)
            out += ids.map { "[\($0)]" }.joined()
            rest = rest[m.range.upperBound...]
        }
        return (out + rest, sources.filter { used.contains($0.id) })
    }
}
