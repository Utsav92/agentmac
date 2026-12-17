import SwiftUI

enum MarkdownBlock: Equatable {
    case heading(Int, String), paragraph(String), bullet(String), code(String, String), table([[String]])

    static func parse(_ text: String) -> [MarkdownBlock] {
        var out: [MarkdownBlock] = [], para: [String] = [], code: [String]?, lang = "", table: [[String]] = []
        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] }
            if !table.isEmpty { out.append(.table(table)); table = [] }
        }
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") {
                if let c = code { out.append(.code(lang, c.joined(separator: "\n"))); code = nil }
                else { flush(); code = []; lang = String(t.dropFirst(3)) }
            } else if code != nil { code!.append(line) }
            else if t.hasPrefix("|"), t.hasSuffix("|"), t.count > 1 {
                if !para.isEmpty { flush() }
                let cells = t.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                if !cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-:".contains($0) } }) { table.append(cells) }
            } else if t.isEmpty { flush() }
            else if let m = t.firstMatch(of: /^(#{1,4})\s+(.*)/) { flush(); out.append(.heading(m.1.count, String(m.2))) }
            else if let m = t.firstMatch(of: /^(?:[-*•]|\d+\.)\s+(.*)/) { flush(); out.append(.bullet(String(m.1))) }
            else { if !table.isEmpty { flush() }; para.append(line) }
        }
        if let c = code { out.append(.code(lang, c.joined(separator: "\n"))) }
        flush()
        return out
    }
}

struct MarkdownRenderer: View {
    var text: String
    /// Inline markdown only; links are stripped so model or document text cannot plant clickable URLs.
    static func inline(_ s: String) -> AttributedString {
        var a = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
        for run in a.runs where run.link != nil { a[run.range].link = nil }
        return a
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(MarkdownBlock.parse(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let s): Text(Self.inline(s)).font(level <= 2 ? .title3.bold() : .headline)
                case .paragraph(let s): Text(Self.inline(s))
                case .bullet(let s):
                    HStack(alignment: .firstTextBaseline, spacing: 7) { Text("•").foregroundStyle(Theme.accent); Text(Self.inline(s)) }
                case .code(let lang, let body): CodeBlockView(language: lang, code: body)
                case .table(let rows):
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                            GridRow { ForEach(Array(row.enumerated()), id: \.offset) { _, cell in Text(Self.inline(cell)).fontWeight(i == 0 ? .semibold : .regular) } }
                            if i == 0 { Divider() }
                        }
                    }
                    .padding(10).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CodeBlockView: View {
    var language: String
    var code: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(language.isEmpty ? "code" : language).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button("Copy", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string)
                }.buttonStyle(.plain).font(.caption2).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal) { Text(code).font(.system(.callout, design: .monospaced)).textSelection(.enabled) }
        }
        .padding(10).background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }
}

#Preview {
    MarkdownRenderer(text: "## Result\nSome **bold** text.\n- one\n- two\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n```swift\nlet x = 1\n```").padding().frame(width: 420)
}
