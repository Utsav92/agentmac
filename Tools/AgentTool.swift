import Foundation

struct ParamSpec: Sendable {
    enum Kind: String, Sendable { case string, stringList, number, bool, rows, json, moves }
    var name: String
    var kind: Kind
    var required: Bool
    static func req(_ n: String, _ k: Kind = .string) -> ParamSpec { .init(name: n, kind: k, required: true) }
    static func opt(_ n: String, _ k: Kind = .string) -> ParamSpec { .init(name: n, kind: k, required: false) }
}

struct ToolSpec: Sendable {
    enum Category: String, Sendable, CaseIterable { case read = "Read-only", file = "File management", app = "Applications", workflow = "Workflow" }
    var id: String
    var name: String
    var summary: String
    var category: Category
    var input: [ParamSpec]
    var output: [String]
    var capabilities: [Capability]
    var risk: RiskLevel
    var timeout: Double = 120
    var undoable = false
    /// Safe to run again after an unclear failure.
    var idempotent = true
}

struct ChangePreview: Sendable, Hashable {
    struct Item: Sendable, Hashable, Identifiable {
        var id: String { before + "→" + after }
        var before: String
        var after: String
    }
    var summary: String
    var targetApp: String?
    var destination: String?
    var items: [Item] = []
    var consequences: String = "No changes to your files."
    var reversible: Bool = true
}

struct ToolOutput: Sendable {
    var summary: String
    var data: ToolArguments = [:]
}

struct Verification: Sendable {
    enum Status: String, Sendable { case verified, unverifiable }
    var status: Status
    var detail: String
    static func ok(_ d: String) -> Verification { .init(status: .verified, detail: d) }
}

struct ToolContext: Sendable {
    var taskID: UUID
    var scope: ResourceScope
    var services: ToolServices
}

struct ToolServices: Sendable {
    var store: Store
    var router: ModelRouter
    var retriever: HybridRetriever
    var accessibility: any AccessibilityControlling
    var apps: any ApplicationControlling
    var screen: any ScreenSelectionProviding
    var planner: @Sendable (String, ResourceScope) async throws -> AgentPlan
    var cancelTask: @Sendable () async -> Void
    var trash: @Sendable (URL) throws -> URL
}

protocol AgentTool: Sendable {
    var spec: ToolSpec { get }
    /// Validates preconditions and scope, and describes what would change. Must not modify anything.
    func preview(_ args: ToolArguments, _ ctx: ToolContext) async throws -> ChangePreview
    func execute(_ args: ToolArguments, _ ctx: ToolContext) async throws -> ToolOutput
    /// Re-observes the world. Throws `verificationFailed` if the expected outcome is absent.
    func verify(_ args: ToolArguments, _ output: ToolOutput, _ ctx: ToolContext) async throws -> Verification
}

struct Tool: AgentTool {
    let spec: ToolSpec
    var previewer: @Sendable (ToolArguments, ToolContext) async throws -> ChangePreview
    var executor: @Sendable (ToolArguments, ToolContext) async throws -> ToolOutput
    var verifier: @Sendable (ToolArguments, ToolOutput, ToolContext) async throws -> Verification
    func preview(_ a: ToolArguments, _ c: ToolContext) async throws -> ChangePreview { try await previewer(a, c) }
    func execute(_ a: ToolArguments, _ c: ToolContext) async throws -> ToolOutput { try await executor(a, c) }
    func verify(_ a: ToolArguments, _ o: ToolOutput, _ c: ToolContext) async throws -> Verification { try await verifier(a, o, c) }
}

extension ToolArguments {
    func str(_ k: String) throws -> String {
        guard let s = self[k]?.string else { throw AgentError.invalidArguments("“\(k)” must be text.") }
        return s
    }
    func strings(_ k: String) throws -> [String] {
        if let s = self[k]?.string { return [s] }
        guard let a = self[k]?.array else { throw AgentError.invalidArguments("“\(k)” must be a list of text values.") }
        return try a.map { guard let s = $0.string else { throw AgentError.invalidArguments("“\(k)” must contain only text.") }; return s }
    }
    func rows(_ k: String) throws -> [[String]] {
        guard let a = self[k]?.array else { throw AgentError.invalidArguments("“\(k)” must be a list of rows.") }
        return a.map { ($0.array ?? [$0]).map(\.display) }
    }
}
