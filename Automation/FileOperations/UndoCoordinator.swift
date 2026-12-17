import Foundation

struct UndoReport: Sendable {
    var undone = 0
    var skipped: [String] = []
    var summary: String {
        "Undid \(undone) operation\(undone == 1 ? "" : "s")." + (skipped.isEmpty ? "" : " Skipped \(skipped.count):\n" + skipped.joined(separator: "\n"))
    }
}

struct UndoCoordinator: Sendable {
    let store: Store
    /// Reverses a batch newest-first. Anything that changed since we touched it is left alone and reported.
    func undo(batch: UUID, scope: ResourceScope, trash: @Sendable (URL) throws -> URL) async throws -> UndoReport {
        var report = UndoReport()
        for op in try await store.fileOps(batch: batch).reversed() where op.undoState == "available" {
            let dest = URL(filePath: op.destination), src = URL(filePath: op.source)
            do {
                _ = try scope.checkWrite(op.destination)
                switch op.type {
                case "move", "rename", "trash":
                    guard SafeFS.fingerprint(dest) == op.fingerprint else { throw AgentError.conflict("\(dest.lastPathComponent) was changed or removed afterwards") }
                    if op.type == "trash" { _ = try scope.checkWrite(op.source) }
                    try FileManager.default.createDirectory(at: src.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try SafeFS.moveExclusive(dest, src)
                case "copy", "create":
                    guard SafeFS.fingerprint(dest) == op.fingerprint else { throw AgentError.conflict("\(dest.lastPathComponent) was edited afterwards") }
                    _ = try trash(dest)
                case "mkdir":
                    let contents = try FileManager.default.contentsOfDirectory(atPath: op.destination).filter { $0 != ".DS_Store" }
                    guard contents.isEmpty else { throw AgentError.conflict("folder \(dest.lastPathComponent) is no longer empty") }
                    _ = try trash(dest)
                default: continue
                }
                try await store.setUndoState(op.id, "undone")
                report.undone += 1
            } catch {
                report.skipped.append(error.localizedDescription)
            }
        }
        return report
    }
}
