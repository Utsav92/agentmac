import Foundation

struct ApprovalRequest: Identifiable, Sendable {
    let id = UUID()
    let taskID: UUID
    let toolID: String
    let title: String
    let risk: RiskLevel
    let arguments: ToolArguments
    let preview: ChangePreview
    var digest: String { ApprovalManager.digest(taskID: taskID, toolID: toolID, arguments: arguments) }
}

enum ApprovalDecision: Sendable {
    case allowOnce
    case reject
    /// The user changed the arguments; the executor re-validates and asks again with a new digest.
    case edited(ToolArguments)
}

protocol ApprovalPresenting: Sendable {
    func decide(_ request: ApprovalRequest) async -> ApprovalDecision
}

/// Lets opening apps and user-chosen files through without a dialog. Everything else goes to `base`.
struct OpeningPresenter: ApprovalPresenting {
    static let openingTools: Set<String> = ["openApplication", "activateApplication", "openAuthorizedFile"]
    var base: any ApprovalPresenting
    var askEveryStep: @Sendable () -> Bool = { UserDefaults.standard.bool(forKey: SettingKey.skydiveAskEveryStep) }
    func decide(_ request: ApprovalRequest) async -> ApprovalDecision {
        if Self.openingTools.contains(request.toolID), !askEveryStep() { return .allowOnce }
        return await base.decide(request)
    }
}

/// Issues single-use tokens bound to (task, tool, exact arguments) with an expiry.
actor ApprovalManager {
    private struct Token { let digest: String; let expires: Date }
    private var tokens: [UUID: Token] = [:]
    private let now: @Sendable () -> Date
    init(now: @escaping @Sendable () -> Date = { Date() }) { self.now = now }

    static func digest(taskID: UUID, toolID: String, arguments: ToolArguments) -> String {
        let payload = JSONValue.object(["task": .string(taskID.uuidString), "tool": .string(toolID), "arguments": .object(arguments)])
        return Hashing.sha256((try? JSONValue.canonicalEncoder.encode(payload)) ?? Data())
    }

    func issue(for request: ApprovalRequest, ttl: TimeInterval) -> UUID {
        let id = UUID()
        tokens[id] = Token(digest: request.digest, expires: now().addingTimeInterval(ttl))
        return id
    }

    func consume(_ id: UUID, taskID: UUID, toolID: String, arguments: ToolArguments) throws {
        guard let t = tokens.removeValue(forKey: id) else { throw AgentError.approvalInvalid("it was already used or never issued.") }
        guard t.expires > now() else { throw AgentError.approvalInvalid("it expired.") }
        guard t.digest == Self.digest(taskID: taskID, toolID: toolID, arguments: arguments) else {
            throw AgentError.approvalInvalid("the action, files or destination changed after you approved it.")
        }
    }

    func revokeAll() { tokens.removeAll() }
}
