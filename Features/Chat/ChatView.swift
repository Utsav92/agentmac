import SwiftUI
import UniformTypeIdentifiers

struct UserMessageBubble: View {
    let item: ChatItem
    var body: some View {
        HStack {
            Spacer(minLength: 60)
            VStack(alignment: .trailing, spacing: 6) {
                ForEach(item.attachments, id: \.self) { ContextChip(symbol: "paperclip", text: $0) }
                Text(item.text).textSelection(.enabled).padding(.horizontal, 13).padding(.vertical, 9)
                    .background(Theme.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }
}

struct AIMessageBubble: View {
    let item: ChatItem
    @State private var shown: Citation?
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.isError ? "exclamationmark.triangle.fill" : "sparkles")
                .foregroundStyle(item.isError ? Theme.warning : Theme.ai).frame(width: 20).padding(.top, 2)
            VStack(alignment: .leading, spacing: 10) {
                MarkdownRenderer(text: item.text)
                if !item.citations.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Sources").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(item.citations) { c in
                            Button { shown = c } label: { ContextChip(symbol: "quote.opening", text: "[\(c.id)] \(c.label)") }
                                .buttonStyle(.plain)
                                .popover(isPresented: Binding(get: { shown == c }, set: { if !$0 { shown = nil } })) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(c.label).font(.headline)
                                        Text(c.snippet).font(.callout).textSelection(.enabled)
                                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: c.path)]) }
                                    }.padding().frame(width: 360)
                                }
                        }
                    }
                }
                if !item.isError {
                    HStack(spacing: 14) {
                        Button("Copy", systemImage: "doc.on.doc") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.text, forType: .string) }
                        Button("Export…", systemImage: "square.and.arrow.up") { Exporter.saveMarkdown(Exporter.markdown(item), name: "AgentMac Summary.md") }
                        ShareLink(item: item.text) { Label("Share…", systemImage: "paperplane") }
                    }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 20)
        }
    }
}

@MainActor
enum Exporter {
    static func markdown(_ item: ChatItem) -> String {
        item.text + (item.citations.isEmpty ? "" : "\n\n## Sources\n" + item.citations.map { "\($0.id). \($0.label)" }.joined(separator: "\n")) + "\n"
    }
    static func saveMarkdown(_ text: String, name: String) {
        let p = NSSavePanel()
        p.nameFieldStringValue = name
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try Data(text.utf8).write(to: url, options: .atomic) } catch { NSApp.presentError(error) }
    }
}

struct StreamingTextView: View {
    var text: String?
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(Theme.ai).symbolEffect(.pulse).frame(width: 20).padding(.top, 2)
            if let text, !text.isEmpty { MarkdownRenderer(text: text) } else { LoadingSkeleton() }
            Spacer(minLength: 20)
        }
    }
}

struct ToolExecutionCard: View {
    let step: RunningTask.StepRow
    var icon: (String, Color) {
        switch step.status {
        case "verified": ("checkmark.seal.fill", Theme.success)
        case "unverifiable": ("questionmark.circle.fill", Theme.warning)
        case "failed": ("xmark.octagon.fill", Theme.destructive)
        case "running": ("arrow.triangle.2.circlepath", Theme.accent)
        default: ("circle.dashed", .secondary)
        }
    }
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon.0).foregroundStyle(icon.1)
            VStack(alignment: .leading, spacing: 2) {
                Text((try? ToolRegistry.standard.tool(step.tool).spec.name) ?? step.tool).font(.callout.weight(.medium))
                Text(step.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }
}

struct TaskProgressCard: View {
    let task: RunningTask
    var body: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(task.goal).font(.headline).lineLimit(2)
                    Spacer()
                    Text(task.paused ? "Paused" : task.state.label).font(.caption).foregroundStyle(.secondary)
                }
                ExecutionTimeline(steps: task.steps)
            }
        }
    }
}

struct ExecutionTimeline: View {
    var steps: [RunningTask.StepRow]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { ForEach(steps) { ToolExecutionCard(step: $0) } }
    }
}

struct PlanReviewCard: View {
    let plan: AgentPlan
    var run: () -> Void
    var discard: () -> Void
    var body: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                Text("Proposed plan").font(.headline)
                ForEach(plan.steps) { s in
                    HStack(alignment: .top) {
                        Text(s.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                        VStack(alignment: .leading) {
                            Text((try? ToolRegistry.standard.tool(s.tool).spec.name) ?? s.tool).font(.callout.weight(.medium))
                            Text(JSONValue.object(s.arguments).display).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(3)
                        }
                        Spacer()
                        if let t = try? ToolRegistry.standard.tool(s.tool) { PermissionBadge(risk: t.spec.risk) }
                    }
                }
                HStack {
                    Button("Discard", action: discard)
                    Spacer()
                    Button("Run Plan", action: run).buttonStyle(.glassProminent).tint(Theme.accent)
                }
            }
        }
    }
}

struct AgentCommandBar: View {
    @Bindable var app: AppModel
    var placeholder = "Ask AgentMac, or describe a task…"
    @FocusState private var focused: Bool
    var body: some View {
        GlassPanel(radius: 20, padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                if !app.attachments.isEmpty {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(app.attachments, id: \.self) { u in
                                ContextChip(symbol: u.hasDirectoryPath ? "folder" : "doc", text: u.lastPathComponent) { app.attachments.removeAll { $0 == u } }
                            }
                        }
                    }
                }
                if app.voice.recording {
                    HStack {
                        Label("Recording", systemImage: "mic.fill").foregroundStyle(Theme.destructive).font(.caption)
                        VoiceWaveform(levels: app.voice.levels)
                        Spacer()
                        Button("Cancel") { app.voice.cancel() }
                        Button("Done") { app.voice.finish() }
                    }
                }
                if app.voice.transcribing {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Transcribing on this Mac…").font(.caption).foregroundStyle(.secondary) }
                }
                if let e = app.voice.error { ErrorBanner(message: e) { app.voice.error = nil } }
                HStack(alignment: .bottom, spacing: 10) {
                    Button { app.pickAttachments() } label: { Image(systemName: "paperclip") }
                        .help("Attach files or a folder").accessibilityLabel("Attach files or a folder").accessibilityIdentifier("composer.attach")
                    Button { app.section = .screen; WindowManager.shared.showMain() } label: { Image(systemName: "camera.viewfinder") }
                        .help("Attach a screen capture").accessibilityLabel("Attach a screen capture")
                    Button { app.startSkydive() } label: { Image(systemName: "airplane") }
                        .help("Skydive: talk and AgentMac works your apps (⌃⌥S)").accessibilityLabel("Start Skydive")
                    TextField(placeholder, text: $app.draft, axis: .vertical)
                        .textFieldStyle(.plain).lineLimit(1...8).font(.body).focused($focused)
                        .onSubmit { app.send() }
                        .accessibilityIdentifier("composer.input")
                    Button { app.startVoice() } label: { Image(systemName: app.voice.recording ? "mic.fill" : "mic") }
                        .help("Push to talk").accessibilityLabel("Voice input").accessibilityIdentifier("composer.voice")
                    if app.busy {
                        Button { app.cancel() } label: { Image(systemName: "stop.circle.fill").font(.title2).foregroundStyle(Theme.destructive) }
                            .keyboardShortcut(".", modifiers: .command).help("Cancel").accessibilityLabel("Cancel")
                    } else {
                        let empty = app.draft.trimmingCharacters(in: .whitespaces).isEmpty
                        let off = app.voice.transcribing || (empty && !app.voice.recording)
                        Button { app.pressEnter() } label: {
                            Label("Enter", systemImage: "return")
                                .font(.callout.weight(.semibold)).imageScale(.medium).foregroundStyle(.white)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Theme.gradient, in: Capsule()).opacity(off ? 0.4 : 1)
                                .contentShape(Capsule())
                        }
                        .disabled(off).help(app.voice.recording ? "Stop listening and send" : "Send")
                        .accessibilityLabel("Enter").accessibilityIdentifier("composer.send")
                    }
                }
                .buttonStyle(.plain).imageScale(.large)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in app.attach(urls.filter(\.isFileURL)); return true }
        .onAppear { focused = true }
    }
}

struct ChatView: View {
    @Bindable var app: AppModel
    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if app.items.isEmpty && !app.busy {
                            EmptyStateView(symbol: "sparkles", title: "Start a conversation", message: "Attach documents for a cited summary, ask about your screen, or describe a task. Begin with /plan to have the model draft a multi-step plan.")
                                .padding(.top, 80)
                        }
                        ForEach(app.items) { item in
                            if item.role == .user { UserMessageBubble(item: item) } else { AIMessageBubble(item: item) }
                        }
                        if let t = app.task { TaskProgressCard(task: t) }
                        else if app.busy { StreamingTextView(text: app.streaming) }
                        if let plan = app.pendingPlan { PlanReviewCard(plan: plan, run: { app.runPendingPlan() }, discard: { app.pendingPlan = nil }) }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(20).frame(maxWidth: 820).frame(maxWidth: .infinity)
                }
                .onChange(of: app.items.count) { proxy.scrollTo("bottom") }
                .onChange(of: app.streaming) { proxy.scrollTo("bottom") }
            }
            AgentCommandBar(app: app).padding([.horizontal, .bottom], 16).frame(maxWidth: 852)
        }
        .navigationTitle(app.privateSession ? "Conversation · Private" : "Conversation")
    }
}
