import SwiftData
import SwiftUI

struct ActivityView: View {
    let app: AppModel
    @Query(sort: \AgentTaskRecord.createdAt, order: .reverse) private var tasks: [AgentTaskRecord]
    @Query(sort: \ActivityRecord.timestamp, order: .reverse) private var events: [ActivityRecord]
    @Query private var ops: [FileOperation]
    @State private var message: String?
    @State private var resuming: (id: UUID, detail: String)?

    private func confirmResume(_ id: UUID) {
        Task {
            do {
                let c = try await app.deps.store.resumableCheckpoint(id: id)
                let left = c.plan.steps.filter { c.outputs[$0.id] == nil }.map(\.tool)
                let roots = Set((c.readRoots ?? []) + (c.writeRoots ?? [])).sorted()
                resuming = (id, """
                    \(c.outputs.count) of \(c.plan.steps.count) steps already finished and will not run again.
                    Still to run: \(left.joined(separator: ", "))
                    Access: \(roots.isEmpty ? "no files or folders" : roots.joined(separator: "\n"))
                    Each change will ask for your approval again. A step that was interrupted partway will be attempted again.
                    """)
            } catch { message = error.localizedDescription }
        }
    }

    var body: some View {
        List {
            if let message { ErrorBanner(message: message) { self.message = nil } }
            Section("Tasks") {
                if tasks.isEmpty { Text("No tasks have run yet.").foregroundStyle(.secondary) }
                ForEach(tasks) { t in
                    let undoable = ops.filter { $0.batchID == t.id && $0.undoState == "available" }.count
                    DisclosureGroup {
                        ForEach(t.steps.sorted { $0.startedAt < $1.startedAt }) { s in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(s.toolID) — \(s.state)").font(.callout)
                                if !s.resultSummary.isEmpty { Text(s.resultSummary).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        if let f = t.failureDescription { Text(f).font(.caption).foregroundStyle(Theme.destructive) }
                    } label: {
                        HStack {
                            Image(systemName: t.state == "completed" ? "checkmark.circle.fill" : t.state == "failed" ? "xmark.octagon.fill" : "circle").foregroundStyle(t.state == "completed" ? Theme.success : t.state == "failed" ? Theme.destructive : .secondary)
                            VStack(alignment: .leading) {
                                Text(t.goal).lineLimit(1)
                                Text("\(t.state) · \(t.createdAt.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if t.state != "completed", !t.checkpoint.isEmpty, !app.busy {
                                Button("Resume…") { confirmResume(t.id) }.controlSize(.small)
                            }
                            if undoable > 0 {
                                Button("Undo \(undoable) change\(undoable == 1 ? "" : "s")") {
                                    let id = t.id
                                    Task { message = await app.undo(taskID: id) }
                                }.controlSize(.small)
                            }
                        }
                    }
                }
            }
            Section("Event log") {
                ForEach(events.prefix(200)) { e in
                    HStack {
                        Image(systemName: e.success ? "checkmark" : "xmark").foregroundStyle(e.success ? Theme.success : Theme.destructive).frame(width: 16)
                        Text(e.sanitizedSummary)
                        Spacer()
                        Text(e.timestamp, format: .dateTime.hour().minute().second()).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Activity")
        .confirmationDialog("Resume this task?", isPresented: Binding(get: { resuming != nil }, set: { if !$0 { resuming = nil } }), presenting: resuming) { r in
            Button("Resume") { app.resume(taskID: r.id) }
            Button("Cancel", role: .cancel) {}
        } message: { r in Text(r.detail) }
    }
}
