import SwiftData
import SwiftUI

struct CommandPaletteView: View {
    @Bindable var app: AppModel
    @Query(sort: \Conversation.updatedAt, order: .reverse) private var recent: [Conversation]
    @AppStorage(SettingKey.languageModel) private var model = "apple-foundation"
    private let suggestions = ["Summarize the attached documents", "Organize a folder", "Find every PDF mentioning machine learning", "What does this error message mean?"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(Theme.gradient)
                Text("AgentMac").font(.headline)
                if let front = WindowManager.shared.previousApp {
                    ApplicationBadge(name: front.localizedName ?? "App", icon: front.icon).foregroundStyle(.secondary)
                }
                Spacer()
                ModelSelector(app: app, selection: $model)
                Button { WindowManager.shared.expandPalette() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .buttonStyle(.plain).help("Open in workspace").accessibilityLabel("Open in workspace")
            }
            AgentCommandBar(app: app)
            if app.busy || !app.items.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(app.items.suffix(4)) { item in
                            if item.role == .user { UserMessageBubble(item: item) } else { AIMessageBubble(item: item) }
                        }
                        if let t = app.task { TaskProgressCard(task: t) } else if app.busy { StreamingTextView(text: app.streaming) }
                    }
                }
                .defaultScrollAnchor(.bottom)
            } else {
                Text("Suggestions").font(.caption).foregroundStyle(.secondary)
                ForEach(suggestions, id: \.self) { s in row(s, "wand.and.stars") { app.draft = s } }
                if !recent.isEmpty {
                    Text("Recent").font(.caption).foregroundStyle(.secondary)
                    ForEach(recent.prefix(3)) { c in row(c.title, "clock") { app.open(c) } }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(width: 680, height: 440, alignment: .top)
        .onExitCommand { WindowManager.shared.hidePalette() }
    }
    private func row(_ text: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(text, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct ModelSelector: View {
    let app: AppModel
    @Binding var selection: String
    var body: some View {
        Picker("Model", selection: $selection) {
            Text("Apple on-device").tag("apple-foundation")
            ForEach(ModelCatalog.all.filter { $0.kind == .language && app.models.isInstalled($0) }) { Text($0.name).tag($0.id) }
        }
        .labelsHidden().fixedSize().accessibilityLabel("Language model")
    }
}
