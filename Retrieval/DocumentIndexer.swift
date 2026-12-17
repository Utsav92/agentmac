import Foundation

struct GroundedAnswer: Sendable {
    var text: String
    var citations: [Citation]
    var warnings: [String]
}

/// Summaries, comparisons and grounded Q&A over extracted documents, sized to the active model's context window.
struct DocumentIntelligence: Sendable {
    let router: ModelRouter

    func summarize(_ urls: [URL], instruction: String, onToken: (@Sendable (String) async -> Void)? = nil) async throws -> GroundedAnswer {
        var sources: [Citation] = [], warnings: [String] = [], blocks: [String] = []
        let budget = await router.contextBudgetChars()
        let perDoc = max(800, budget / max(1, urls.count))
        for url in urls {
            try Task.checkCancellation()
            let doc = try await DocumentExtractor.extract(url)
            warnings += doc.warnings.map { "\(doc.name): \($0)" }
            let chunks = TextChunker.chunk(doc, maxChars: min(1400, perDoc), overlap: 80)
            guard !chunks.isEmpty else { continue }
            let take = max(1, perDoc / 1400)
            let picked = Self.spread(chunks, count: take)
            if picked.count < chunks.count { warnings.append("\(doc.name): summary is based on \(picked.count) of \(chunks.count) sections (context window limit).") }
            for c in picked {
                let cite = Citation(id: sources.count + 1, path: url.path(percentEncoded: false), fileName: doc.name, page: c.page, snippet: String(c.text.prefix(280)))
                sources.append(cite)
                blocks.append("[\(cite.id)] (\(cite.label))\n\(c.text)")
            }
        }
        guard !sources.isEmpty else { throw AgentError.failed("None of the selected files contained readable text.\n" + warnings.joined(separator: "\n")) }
        let turns = PromptBuilder.grounded(request: instruction, blocks: blocks)
        let raw = try await router.complete(turns, onToken: onToken)
        let clean = CitationManager.sanitize(raw, sources: sources)
        // If the model cited nothing, list what it was given rather than inventing markers.
        if clean.used.isEmpty { warnings.append("The model did not place inline citations; the sources it was given are listed.") }
        return GroundedAnswer(text: clean.text, citations: clean.used.isEmpty ? sources : clean.used, warnings: warnings)
    }

    func answer(_ question: String, hits: [SearchHit], onToken: (@Sendable (String) async -> Void)? = nil) async throws -> GroundedAnswer {
        var budget = await router.contextBudgetChars()
        var kept: [SearchHit] = []
        for h in hits where h.text.count < budget { kept.append(h); budget -= h.text.count }
        let sources = CitationManager.citations(for: kept)
        let blocks = zip(sources, kept).map { "[\($0.id)] (\($0.label))\n\($1.text)" }
        let raw = try await router.complete(PromptBuilder.grounded(request: question, blocks: blocks), onToken: onToken)
        let clean = CitationManager.sanitize(raw, sources: sources)
        return GroundedAnswer(text: clean.text, citations: clean.used.isEmpty ? sources : clean.used, warnings: [])
    }

    static func spread<T>(_ items: [T], count: Int) -> [T] {
        guard items.count > count else { return items }
        guard count > 1 else { return [items[0]] }
        return (0..<count).map { items[$0 * (items.count - 1) / (count - 1)] }
    }
}
