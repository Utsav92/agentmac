import Foundation

enum Intent: String, Sendable, CaseIterable {
    case organizeFolder, summarize, compare, report, search, screen, openApplication, chat
}

enum IntentClassifier {
    /// Deterministic. Looks only at the user's own words and the number of attachments, never at file contents.
    static func classify(_ text: String, attachments: Int, hasScreenshot: Bool = false) -> Intent {
        let t = text.lowercased()
        func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
        if has(#"\b(organi[sz]e|tidy|clean up|sort)\b.*\b(folder|downloads|files|desktop|directory)\b"#) { return .organizeFolder }
        if has(#"^\s*((hey|please|can you|could you)[, ]+)*(open|launch)\b"#) { return .openApplication }
        if hasScreenshot || has(#"\b(on my screen|this window|visible|screenshot)\b"#) { return .screen }
        if has(#"\b(create|write|generate|make|save)\b.*\breport\b"#), attachments > 0 { return .report }
        if has(#"\b(compare|contrast|contradictions?|differences?)\b"#), attachments >= 2 { return .compare }
        if has(#"^\s*(find|search|locate)\b"#) || has(#"\b(which|what) (file|document|pdf|spreadsheet)\b"#) { return .search }
        if has(#"^\s*(open|launch|start)\s+[\w .]+$"#), attachments == 0 { return .openApplication }
        if attachments > 0, has(#"\b(summari[sz]e|summary|tl;?dr|key points|overview|deadlines|action items|task list|extract|what|explain)\b"#) { return .summarize }
        return .chat
    }
}
