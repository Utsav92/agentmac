import SwiftUI

struct FileChangePreview: View {
    @Binding var move: PlannedMove
    var root: URL
    var body: some View {
        HStack(spacing: 10) {
            Toggle("Include \(URL(filePath: move.source).lastPathComponent)", isOn: $move.include).labelsHidden().toggleStyle(.checkbox)
            Text(URL(filePath: move.source).lastPathComponent).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.right").foregroundStyle(Theme.accent)
            TextField("Folder", text: Binding(
                get: { URL(filePath: move.destination).deletingLastPathComponent().lastPathComponent },
                set: { name in
                    let safe = name.replacingOccurrences(of: "/", with: "-")
                    guard !safe.isEmpty, safe != "..", safe != "." else { return }
                    move.destination = root.appending(path: safe).appending(path: URL(filePath: move.destination).lastPathComponent).path(percentEncoded: false)
                }))
                .textFieldStyle(.roundedBorder).frame(width: 150)
            Text(move.reason).font(.caption).foregroundStyle(.secondary).frame(width: 190, alignment: .leading).lineLimit(2)
        }
        .opacity(move.include ? 1 : 0.45)
    }
}

struct FileOrganizerView: View {
    let app: AppModel
    @State private var folder: URL?
    @State private var mode = GroupingMode.category
    @State private var moves: [PlannedMove] = []
    @State private var duplicates: [DuplicateGroup] = []
    @State private var message: String?
    @State private var busy = false
    @State private var lastTask: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Choose Folder…", systemImage: "folder") {
                    if let u = AppModel.pickFolder("Choose the folder to organize. You will review every move first.") { folder = u; analyze() }
                }.accessibilityIdentifier("organizer.choose")
                if let folder { ContextChip(symbol: "folder.fill", text: folder.path(percentEncoded: false)) }
                Spacer()
                Picker("Group", selection: $mode) { ForEach(GroupingMode.allCases) { Text($0.rawValue).tag($0) } }
                    .fixedSize().onChange(of: mode) { analyze() }
            }
            if let message { ErrorBanner(message: message) { self.message = nil } }
            if moves.isEmpty {
                Spacer()
                if busy { ProgressView("Analyzing…").frame(maxWidth: .infinity) }
                else { EmptyStateView(symbol: "folder.badge.gearshape", title: folder == nil ? "Choose a folder" : "Nothing to move", message: "AgentMac proposes subfolders from file names, types and document text. Nothing moves until you approve, nothing is overwritten, and every move can be undone.") }
                Spacer()
            } else {
                List {
                    ForEach($moves) { $m in FileChangePreview(move: $m, root: folder!) }
                    if !duplicates.isEmpty {
                        Section("Identical files (for your information; nothing is deleted)") {
                            ForEach(duplicates) { g in
                                Text(g.paths.map { URL(filePath: $0).lastPathComponent }.joined(separator: "  =  ") + "   ·   " + ByteCountFormatter.string(fromByteCount: Int64(g.bytes), countStyle: .file)).font(.caption)
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
            HStack {
                if let id = lastTask {
                    Button("Undo Last Organization", systemImage: "arrow.uturn.backward") {
                        Task { message = await app.undo(taskID: id); lastTask = nil; analyze() }
                    }
                }
                Spacer()
                Button("Review & Move \(moves.filter(\.include).count) Files…") { apply() }
                    .buttonStyle(.glassProminent).tint(Theme.accent)
                    .disabled(busy || folder == nil || !moves.contains(where: \.include))
            }
        }
        .padding()
        .navigationTitle("File Organizer")
    }

    private func analyze() {
        guard let folder else { return }
        busy = true; moves = []; duplicates = []
        let mode = mode
        Task {
            defer { busy = false }
            do {
                moves = try await FileOrganizer.propose(folder: folder, mode: mode)
                duplicates = try await Task.detached { try FileOrganizer.duplicates(in: folder) }.value
            } catch { message = error.localizedDescription }
        }
    }
    private func apply() {
        guard let folder else { return }
        let chosen = moves.filter(\.include)
        let plan = AgentPlan(goal: "Organize \(folder.lastPathComponent)", steps: [
            .init(id: "step-1", tool: "moveApprovedFiles", arguments: ["moves": .array(chosen.map(\.json))], expectedResult: "Approved files moved", timeout: 600),
        ])
        busy = true
        Task {
            let o = await app.execute(plan, scope: app.permissions.scope(read: [folder], write: [folder]))
            busy = false
            if o.state == .completed { lastTask = o.taskID; analyze() } else { message = o.error }
        }
    }
}
