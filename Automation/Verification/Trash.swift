import Foundation

enum SystemTrash {
    static let move: @Sendable (URL) throws -> URL = { url in
        var out: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &out)
        guard let out = out as URL? else { throw AgentError.failed("macOS did not report where the item was trashed.") }
        return out
    }
}
