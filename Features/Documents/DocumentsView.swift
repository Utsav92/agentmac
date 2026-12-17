import PDFKit
import SwiftUI

struct DocumentPreview: NSViewRepresentable {
    let url: URL
    var page: Int?
    var highlight: String?
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView(); v.autoScales = true; return v
    }
    func updateNSView(_ v: PDFView, context: Context) {
        if v.document?.documentURL != url { v.document = PDFDocument(url: url) }
        guard let doc = v.document else { return }
        if let page, let p = doc.page(at: page - 1) { v.go(to: p) }
        if let needle = highlight.map({ String($0.prefix(60)) }), let sel = doc.findString(needle, withOptions: .caseInsensitive).first(where: { s in page == nil || s.pages.first.map { doc.index(for: $0) + 1 } == page }) {
            sel.color = NSColor(Theme.ai).withAlphaComponent(0.4)
            v.highlightedSelections = [sel]; v.go(to: sel)
        } else { v.highlightedSelections = nil }
    }
}

struct DocumentsView: View {
    let app: AppModel
    @State private var files: [URL] = []
    @State private var selected: URL?
    @State private var question = ""
    @State private var answer: GroundedAnswer?
    @State private var cited: Citation?
    @State private var related: [SearchHit] = []
    @State private var status = ""
    @State private var busy = false
    @State private var work: Task<Void, Never>?

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Indexed folders").font(.headline)
                ForEach(app.permissions.grants) { g in
                    HStack {
                        Image(systemName: "folder").foregroundStyle(Theme.accent)
                        Text(URL(filePath: g.path).lastPathComponent).help(g.path)
                        Spacer()
                        Button { Task { await app.permissions.revoke(g); await refresh() } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain).help("Revoke access and remove from the index").accessibilityLabel("Revoke \(g.path)")
                    }
                }
                Button("Add Folder…", systemImage: "plus") { addFolder() }
                Button("Update Index", systemImage: "arrow.clockwise") { reindex() }.disabled(app.permissions.grants.isEmpty || busy)
                Text(status).font(.caption).foregroundStyle(.secondary)
                Divider()
                Text("Open documents").font(.headline)
                List(files, id: \.self, selection: $selected) { Label($0.lastPathComponent, systemImage: "doc.text") }.listStyle(.inset)
                HStack {
                    Button("Open…") {
                        let p = NSOpenPanel(); p.allowsMultipleSelection = true
                        if p.runModal() == .OK { files += p.urls.filter { !files.contains($0) }; selected = selected ?? files.first }
                    }
                    Button("Clear") { files = []; selected = nil; answer = nil }
                }
            }
            .padding(12).frame(minWidth: 210, idealWidth: 240, maxWidth: 300)

            Group {
                if let url = cited.map({ URL(filePath: $0.path) }) ?? selected {
                    if url.pathExtension.lowercased() == "pdf" { DocumentPreview(url: url, page: cited?.page, highlight: cited?.snippet) }
                    else { TextPreview(url: url) }
                } else { EmptyStateView(symbol: "doc.text.magnifyingglass", title: "No document open", message: "Open documents to preview and ask about them, or index folders for natural-language search.") }
            }
            .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 10) {
                Text("Ask").font(.headline)
                TextField(files.isEmpty ? "Search indexed files…" : "Ask about the open documents…", text: $question, axis: .vertical).onSubmit { ask() }
                HStack {
                    Button("Ask") { ask() }.disabled(question.isEmpty || busy)
                    if !files.isEmpty {
                        Button("Summarize") { question = "Summarize these documents."; ask() }.disabled(busy)
                        Button("Compare") { question = "Compare these documents and list any contradictions."; ask() }.disabled(busy || files.count < 2)
                    }
                    if busy { Button("Cancel") { work?.cancel() }; ProgressView().controlSize(.small) }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if let answer {
                            MarkdownRenderer(text: answer.text)
                            ForEach(answer.citations) { c in
                                Button { cited = c } label: { ContextChip(symbol: "quote.opening", text: "[\(c.id)] \(c.label)") }.buttonStyle(.plain)
                            }
                            ForEach(answer.warnings, id: \.self) { Text($0).font(.caption).foregroundStyle(Theme.warning) }
                            HStack {
                                Button("Export Summary…") { Exporter.saveMarkdown(Exporter.markdown(.init(role: .assistant, text: answer.text, citations: answer.citations)), name: "Summary.md") }
                                Button("Save as Note") {
                                    let d = app.deps, t = String(answer.text.prefix(2000)), src = answer.citations.first?.path ?? "Documents"
                                    Task { do { try await d.memory.add(t, type: .semantic, source: src, expires: nil, box: d.box); status = "Saved to Memory" } catch { status = error.localizedDescription } }
                                }
                            }
                        }
                        if !related.isEmpty {
                            Text("Related passages").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(related) { h in
                                Button {
                                    cited = Citation(id: 0, path: h.path, fileName: h.fileName, page: h.page, snippet: h.text)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(h.page.map { "\(h.fileName), p. \($0)" } ?? h.fileName).font(.caption.weight(.medium))
                                        Text(h.text).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(12).frame(minWidth: 260, idealWidth: 320, maxWidth: 420)
        }
        .navigationTitle("Documents")
        .task { await refresh() }
        .onChange(of: selected) { cited = nil }
    }

    private func refresh() async {
        if let s = try? await app.deps.retriever.stats() { status = "\(s.documents) files · \(s.chunks) passages indexed" }
    }
    private func addFolder() {
        guard let url = AppModel.pickFolder("Choose a folder AgentMac may read and index. This grants read access only.") else { return }
        do { try app.permissions.grant(url, write: false, sessionOnly: false, expires: nil); reindex() } catch { status = error.localizedDescription }
    }
    private func reindex() {
        let scope = app.permissions.scope(read: [], write: []), r = app.deps.retriever, roots = app.permissions.grants.map(\.path)
        busy = true; status = "Indexing…"
        work = Task {
            defer { busy = false }
            do {
                var total = IndexReport()
                for root in roots {
                    let rep = try await r.index(root: URL(filePath: root), scope: scope)
                    total.indexed += rep.indexed; total.unchanged += rep.unchanged; total.removed += rep.removed; total.failures += rep.failures
                }
                status = "\(total.indexed) indexed, \(total.unchanged) unchanged, \(total.removed) removed" + (total.failures.isEmpty ? "" : ", \(total.failures.count) could not be read")
            } catch is CancellationError { status = "Indexing cancelled" }
            catch { status = error.localizedDescription }
        }
    }
    private func ask() {
        let q = question, d = app.deps, open = files
        let scope = app.permissions.scope(read: open, write: [])
        busy = true; answer = nil; related = []
        work = Task {
            defer { busy = false }
            do {
                let intel = DocumentIntelligence(router: d.router)
                if open.isEmpty {
                    let hits = try await d.retriever.search(q, scope: scope)
                    related = hits
                    answer = hits.isEmpty ? GroundedAnswer(text: "Nothing in your indexed files matches that.", citations: [], warnings: []) : try await intel.answer(q, hits: hits)
                } else {
                    answer = try await intel.summarize(open, instruction: q)
                    related = (try? await d.retriever.search(q, scope: scope, limit: 4)) ?? []
                }
            } catch is CancellationError {
            } catch { answer = GroundedAnswer(text: error.localizedDescription, citations: [], warnings: []) }
        }
    }
}

struct TextPreview: View {
    let url: URL
    @State private var text = ""
    var body: some View {
        ScrollView { Text(text).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
            .task(id: url) {
                let u = url
                text = (try? await DocumentExtractor.extract(u).text) ?? "This file could not be previewed."
            }
    }
}
