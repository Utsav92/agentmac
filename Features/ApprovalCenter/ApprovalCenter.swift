import Observation
import SwiftUI

/// Presents approval requests one at a time and suspends the executor until the user answers.
@MainActor @Observable
final class ApprovalCenter: ApprovalPresenting {
    private(set) var current: ApprovalRequest?
    private var continuation: CheckedContinuation<ApprovalDecision, Never>?
    private var queue: [(ApprovalRequest, CheckedContinuation<ApprovalDecision, Never>)] = []

    nonisolated func decide(_ request: ApprovalRequest) async -> ApprovalDecision {
        await withTaskCancellationHandler {
            await enqueue(request)
        } onCancel: {
            Task { @MainActor in self.rejectAll() }
        }
    }
    private func enqueue(_ request: ApprovalRequest) async -> ApprovalDecision {
        if Task.isCancelled { return .reject }
        return await withCheckedContinuation { c in
            queue.append((request, c))
            showNext()
            WindowManager.shared.showMain()
        }
    }
    private func showNext() {
        guard continuation == nil, !queue.isEmpty else { return }
        (current, continuation) = { let (r, c) = queue.removeFirst(); return (r, c) }()
    }
    func resolve(_ decision: ApprovalDecision) {
        let c = continuation
        continuation = nil; current = nil
        c?.resume(returning: decision)
        showNext()
    }
    func rejectAll() {
        let waiting = queue; queue = []
        waiting.forEach { $0.1.resume(returning: .reject) }
        if continuation != nil { resolve(.reject) }
    }
}

struct ApprovalCard: View {
    let request: ApprovalRequest
    let resolve: (ApprovalDecision) -> Void
    @State private var excluded = Set<Int>()
    @State private var editing = false
    @State private var json = ""
    @State private var jsonError: String?

    private var moves: [JSONValue]? { request.toolID == "moveApprovedFiles" ? request.arguments["moves"]?.array : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "hand.raised.fill").font(.title2).foregroundStyle(Theme.gradient)
                VStack(alignment: .leading) {
                    Text(request.title).font(.title3.bold())
                    Text(request.preview.summary).foregroundStyle(.secondary)
                }
                Spacer()
                PermissionBadge(risk: request.risk)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 7) {
                if let app = request.preview.targetApp { row("Application", app) }
                if let d = request.preview.destination { row("Destination", d) }
                row("Consequences", request.preview.consequences)
                row("Reversibility", request.preview.reversible ? "Can be undone or reverted" : "May not be reversible")
                row("Approval scope", "This exact action, once. Any change to files or destination voids it.")
            }
            if editing {
                TextEditor(text: $json).font(.system(.callout, design: .monospaced)).frame(height: 180)
                    .accessibilityLabel("Action arguments")
                if let jsonError { Text(jsonError).font(.caption).foregroundStyle(Theme.destructive) }
            } else if !request.preview.items.isEmpty {
                Text(moves == nil ? "Proposed changes" : "Affected files. Untick any you want left where it is.").font(.headline)
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(request.preview.items.enumerated()), id: \.offset) { i, item in
                            HStack(alignment: .top, spacing: 8) {
                                if moves != nil {
                                    Toggle("Include", isOn: Binding(get: { !excluded.contains(i) }, set: { if $0 { excluded.remove(i) } else { excluded.insert(i) } }))
                                        .labelsHidden().toggleStyle(.checkbox)
                                }
                                side(item.before)
                                Image(systemName: "arrow.right").foregroundStyle(Theme.accent).padding(.top, 6)
                                side(item.after)
                            }
                        }
                    }
                }
                .frame(maxHeight: 260)
            }
            HStack {
                Button("Reject", role: .cancel) { resolve(.reject) }.keyboardShortcut(.cancelAction).accessibilityIdentifier("approval.reject")
                if moves == nil {
                    Button(editing ? "Discard Edits" : "Edit Plan") {
                        if !editing {
                            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                            json = String(decoding: (try? e.encode(request.arguments)) ?? Data(), as: UTF8.self)
                        }
                        editing.toggle()
                    }
                }
                Spacer()
                Button(primaryTitle) { confirm() }
                    .buttonStyle(.glassProminent).tint(request.risk == .sensitiveChange ? Theme.destructive : Theme.accent)
                    .disabled(moves.map { $0.count == excluded.count } ?? false)
                    .accessibilityIdentifier("approval.allow")
            }
        }
        .padding(22).frame(width: 640)
    }
    private var primaryTitle: String {
        if editing { return "Review Edited Action" }
        if !excluded.isEmpty { return "Review \((moves?.count ?? 0) - excluded.count) Files" }
        return "Allow Once"
    }
    private func confirm() {
        if editing {
            do { resolve(.edited(try JSONDecoder().decode(ToolArguments.self, from: Data(json.utf8)))) }
            catch { jsonError = "That is not valid JSON." }
        } else if let moves, !excluded.isEmpty {
            resolve(.edited(["moves": .array(moves.enumerated().filter { !excluded.contains($0.offset) }.map(\.element))]))
        } else { resolve(.allowOnce) }
    }
    private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(v).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }.font(.callout)
    }
    private func side(_ text: String) -> some View {
        Text(text.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.system(.caption, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading).padding(7)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))
    }
}
