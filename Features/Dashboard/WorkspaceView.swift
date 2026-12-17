import SwiftData
import SwiftUI

struct HomeView: View {
    @Bindable var app: AppModel
    private let cards: [(String, String, String, AppSection)] = [
        ("doc.text.magnifyingglass", "Understand documents", "Cited summaries and comparisons of PDFs, Office files and notes", .documents),
        ("macwindow.on.rectangle", "Ask about your screen", "Pick a window or open a screenshot, then ask", .screen),
        ("folder.badge.gearshape", "Organize a folder", "Preview every move, approve, verify, undo", .organizer),
        ("point.3.connected.trianglepath.dotted", "Build a workflow", "Chain tools into a reusable, approval-gated graph", .workflows),
    ]
    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                VStack(spacing: 8) {
                    Image(systemName: "sparkles").font(.system(size: 46)).foregroundStyle(Theme.gradient)
                    Text("Your Mac. Your intelligence.").font(.system(size: 28, weight: .semibold, design: .rounded))
                    Text("Model: \(app.models.statusLine) · on-device").font(.callout).foregroundStyle(.secondary)
                }.padding(.top, 50)
                AgentCommandBar(app: app).frame(maxWidth: 680)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 14)], spacing: 14) {
                    ForEach(cards, id: \.1) { symbol, title, text, target in
                        Button { app.section = target } label: {
                            GlassPanel {
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: symbol).font(.title2).foregroundStyle(Theme.accent).frame(width: 30)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(title).font(.headline)
                                        Text(text).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                                    }
                                    Spacer(minLength: 0)
                                }.frame(minHeight: 48)
                            }
                        }.buttonStyle(.plain)
                    }
                }.frame(maxWidth: 680)
            }.padding(24).frame(maxWidth: .infinity)
        }
        .navigationTitle("Home")
    }
}

struct InspectorView: View {
    let app: AppModel
    var body: some View {
        Form {
            Section("Current application") {
                if let front = WindowManager.shared.previousApp { ApplicationBadge(name: front.localizedName ?? "App", icon: front.icon) } else { Text("AgentMac") }
            }
            Section("Context") {
                if app.attachments.isEmpty && app.screen.image == nil { Text("Nothing selected").foregroundStyle(.secondary) }
                ForEach(app.attachments, id: \.self) { Label($0.lastPathComponent, systemImage: $0.hasDirectoryPath ? "folder" : "doc") }
                if app.screen.image != nil { Label(app.screen.label, systemImage: "photo") }
            }
            Section("Task") {
                if let t = app.task {
                    LabeledContent("State", value: t.paused ? "Paused" : t.state.label)
                    ExecutionTimeline(steps: t.steps)
                } else { Text("No task running").foregroundStyle(.secondary) }
            }
            Section("Permissions") {
                LabeledContent("Folder grants", value: "\(app.permissions.grants.count)")
                LabeledContent("Authorized apps", value: "\(AXPolicy.authorizedApps().count)")
                LabeledContent("Private session", value: app.privateSession ? "On" : "Off")
            }
            Section("Active tools") {
                LabeledContent("Registered", value: "\(ToolRegistry.standard.specs.count)")
            }
            Section("Model") {
                LabeledContent("Language", value: app.models.statusLine)
                LabeledContent("Runs", value: "On this Mac")
            }
            Section("Resources") {
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    LabeledContent("Memory", value: ResourceMonitor.memoryLine())
                }
                LabeledContent("Thermal", value: ResourceMonitor.thermal)
            }
        }
        .formStyle(.grouped)
    }
}

struct WorkspaceView: View {
    @Bindable var app: AppModel
    @Query(sort: \Conversation.updatedAt, order: .reverse) private var conversations: [Conversation]
    @AppStorage(SettingKey.onboarded) private var onboarded = false
    @AppStorage("general.inspector") private var inspector = true

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<AppSection?>(get: { app.section }, set: { if let s = $0 { app.section = s } })) {
                Section {
                    label(.home)
                    Button { app.newConversation() } label: { Label("New Conversation", systemImage: "square.and.pencil") }
                        .buttonStyle(.plain).keyboardShortcut("n").accessibilityIdentifier("sidebar.new")
                    label(.chat)
                }
                if !conversations.isEmpty {
                    Section("Recent Conversations") {
                        ForEach(conversations.prefix(12)) { c in
                            Button { app.open(c) } label: { Label(c.title, systemImage: "text.bubble").lineLimit(1) }
                                .buttonStyle(.plain)
                                .contextMenu { Button("Delete Conversation", role: .destructive) { app.delete(c) } }
                        }
                    }
                }
                Section("Tools") { ForEach([AppSection.screen, .documents, .organizer, .workflows]) { label($0) } }
                Section("Library") { ForEach([AppSection.memory, .activity, .models, .settings]) { label($0) } }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 225)
        } detail: {
            // A plain side panel. SwiftUI's .inspector() here put NSSplitView into a constraint loop that aborted the app (see Scripts/smoke.sh).
            HStack(spacing: 0) {
            Group {
                switch app.section {
                case .home: HomeView(app: app)
                case .chat: ChatView(app: app)
                case .screen: ScreenIntelligenceView(model: app.screen)
                case .documents: DocumentsView(app: app)
                case .organizer: FileOrganizerView(app: app)
                case .workflows: WorkflowBuilderView(app: app)
                case .memory: MemoryView(app: app)
                case .activity: ActivityView(app: app)
                case .models: ModelManagerView(model: app.models)
                case .settings: SettingsView(app: app)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if inspector {
                Divider()
                InspectorView(app: app).frame(width: 250)
            }
            }
            .toolbar {
                if app.busy || app.task != nil {
                    Button("Stop", systemImage: "stop.fill") { app.stopEverything() }.tint(Theme.destructive).help("Emergency stop")
                }
                Button("Inspector", systemImage: "sidebar.right") { inspector.toggle() }
            }
        }
        .sheet(item: Binding(get: { app.approvalCenter.current }, set: { if $0 == nil, app.approvalCenter.current != nil { app.approvalCenter.resolve(.reject) } })) { req in
            ApprovalCard(request: req) { app.approvalCenter.resolve($0) }.id(req.id).interactiveDismissDisabled()
        }
        .sheet(isPresented: Binding(get: { !onboarded }, set: { onboarded = !$0 })) { OnboardingView { onboarded = true } }
    }
    private func label(_ s: AppSection) -> some View {
        Label(s.title, systemImage: s.symbol).tag(s).accessibilityIdentifier("sidebar.\(s.rawValue)")
    }
}
