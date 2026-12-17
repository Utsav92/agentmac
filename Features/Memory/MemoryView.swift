import SwiftUI

struct MemoryCard: View {
    let item: MemoryItem
    var edit: () -> Void
    var forget: () -> Void
    var body: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(item.type).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                    Spacer()
                    Button("Edit", action: edit).controlSize(.small)
                    Button("Forget", role: .destructive, action: forget).controlSize(.small)
                }
                Text(item.content).textSelection(.enabled)
                Text("Origin: \(item.source) · \(item.createdAt.formatted(date: .abbreviated, time: .shortened))" + (item.expires.map { " · expires \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct MemoryView: View {
    let app: AppModel
    @AppStorage(SettingKey.memoryEnabled) private var enabled = true
    @State private var items: [MemoryItem] = []
    @State private var editing: MemoryItem?
    @State private var adding = false
    @State private var text = ""
    @State private var type = MemoryType.preference
    @State private var days = 0
    @State private var message: String?
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Toggle("Use memory in answers", isOn: $enabled)
                    Spacer()
                    Button("Remember Something…", systemImage: "plus") { text = ""; days = 0; adding = true }
                    Button("Clear All", role: .destructive) { confirmClear = true }.disabled(items.isEmpty)
                }
                if let message { ErrorBanner(message: message) { self.message = nil } }
                if items.isEmpty { EmptyStateView(symbol: "brain", title: "No memories", message: "Only things you explicitly save appear here, encrypted on this Mac. You can also type “Remember: …” in a conversation.") }
                ForEach(items) { item in
                    MemoryCard(item: item, edit: { text = item.content; editing = item }, forget: {
                        Task { try? await app.deps.memory.forget(item.id); await reload() }
                    })
                }
            }.padding()
        }
        .navigationTitle("Memory")
        .task { await reload() }
        .sheet(isPresented: Binding(get: { adding || editing != nil }, set: { if !$0 { adding = false; editing = nil } })) {
            VStack(alignment: .leading, spacing: 12) {
                Text(editing == nil ? "Remember" : "Edit memory").font(.title3.bold())
                TextEditor(text: $text).frame(height: 110)
                if editing == nil { Picker("Type", selection: $type) { ForEach(MemoryType.allCases) { Text($0.rawValue).tag($0) } } }
                Picker("Expires", selection: $days) {
                    Text("Never").tag(0); Text("In a week").tag(7); Text("In a month").tag(30); Text("In a year").tag(365)
                }
                HStack {
                    Spacer()
                    Button("Cancel") { adding = false; editing = nil }
                    Button("Save") { save() }.buttonStyle(.glassProminent).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }.padding(20).frame(width: 440)
        }
        .confirmationDialog("Delete every saved memory?", isPresented: $confirmClear) {
            Button("Delete All Memory", role: .destructive) { Task { try? await app.deps.memory.clear(); await reload() } }
        }
    }
    private func reload() async {
        do { items = try await app.deps.memory.all(box: app.deps.box) } catch { message = error.localizedDescription }
    }
    private func save() {
        let e = editing, t = text, d = app.deps, kind = type
        let retention = UserDefaults.standard.integer(forKey: SettingKey.memoryRetentionDays)
        let n = days > 0 ? days : retention
        let exp: Date? = n > 0 ? Date.now.addingTimeInterval(Double(n) * 86_400) : nil
        adding = false; editing = nil
        Task {
            do {
                if let e { try await d.memory.edit(e.id, text: t, expires: exp, box: d.box) } else { try await d.memory.add(t, type: kind, source: "Added by you in Memory", expires: exp, box: d.box) }
            } catch { message = error.localizedDescription }
            await reload()
        }
    }
}
