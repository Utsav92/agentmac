import Foundation

struct WorkflowNodeDef: Codable, Sendable, Identifiable, Hashable {
    struct Condition: Codable, Sendable, Hashable { var node: String; var contains: String; var negate: Bool }
    struct Loop: Codable, Sendable, Hashable { var over: String; var maxIterations: Int }
    var id: String
    var tool: String
    var arguments: ToolArguments
    var dependsOn: [String]
    var retries: Int
    var continueOnError: Bool
    var condition: Condition?
    /// Bounded repetition: runs once per element of `over` (e.g. "$input.files"), exposing `$input.item`.
    var loop: Loop?
    var x: Double
    var y: Double
}

struct WorkflowDefinition: Codable, Sendable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var nodes: [WorkflowNodeDef]
    static let maxIterations = 200

    @discardableResult
    static func decodeValidated(_ data: Data, registry: ToolRegistry) throws -> WorkflowDefinition {
        guard data.count < 1 << 20 else { throw AgentError.invalidPlan("workflow file is too large.") }
        let w: WorkflowDefinition
        do { w = try JSONDecoder().decode(WorkflowDefinition.self, from: data) } catch { throw AgentError.invalidPlan("this is not an AgentMac workflow file.") }
        try w.validate(registry: registry)
        return w
    }

    func validate(registry: ToolRegistry) throws {
        guard !nodes.isEmpty, nodes.count <= 100 else { throw AgentError.invalidPlan("a workflow needs between 1 and 100 nodes.") }
        let ids = Set(nodes.map(\.id))
        guard ids.count == nodes.count else { throw AgentError.invalidPlan("node ids must be unique.") }
        for n in nodes {
            let t = try registry.tool(n.tool)
            try ToolRegistry.validate(n.arguments, against: t.spec)
            guard (0...2).contains(n.retries) else { throw AgentError.invalidPlan("\(n.id): retries must be 0–2.") }
            if let l = n.loop, !(1...Self.maxIterations).contains(l.maxIterations) { throw AgentError.invalidPlan("\(n.id): loops must be bounded to 1–\(Self.maxIterations) iterations.") }
            var needed = References.stepIDs(in: .object(n.arguments))
            if let c = n.condition { needed.insert(c.node) }
            for d in needed.union(n.dependsOn) where !ids.contains(d) { throw AgentError.invalidPlan("\(n.id) refers to unknown node “\(d)”.") }
            if let missing = needed.subtracting(n.dependsOn).first { throw AgentError.invalidPlan("\(n.id) uses “\(missing)” but is not connected to it.") }
        }
        _ = try PlanValidator.topological(nodes.map { ($0.id, $0.dependsOn) })
    }

    var usesFolder: Bool { String(describing: nodes).contains("input.folder") }

    private static func node(_ id: String, _ tool: String, _ args: ToolArguments, _ deps: [String], _ x: Double, _ y: Double) -> WorkflowNodeDef {
        .init(id: id, tool: tool, arguments: args, dependsOn: deps, retries: 0, continueOnError: false, x: x, y: y)
    }
    static let templates: [WorkflowDefinition] = [
        .init(name: "Research Assistant", nodes: [
            node("summaries", "summarizeDocument", ["paths": "$input.files"], [], 40, 40),
            node("compare", "compareDocuments", ["paths": "$input.files"], [], 40, 210),
            node("report", "createMarkdownReport", ["path": "{{input.output}}/Research Report.md", "title": "Research Report", "content": "## Summary\n\n{{summaries.text}}\n\n## Comparison\n\n{{compare.text}}"], ["summaries", "compare"], 340, 120),
        ]),
        .init(name: "Downloads Organizer", nodes: [
            node("classify", "classifyDocuments", ["folder": "$input.folder"], [], 40, 120),
            node("preview", "previewFileChanges", ["moves": "$classify.moves"], ["classify"], 300, 120),
            node("move", "moveApprovedFiles", ["moves": "$preview.moves"], ["preview"], 560, 120),
        ]),
        .init(name: "Screenshot to Report", nodes: [
            node("text", "captureSelectedWindow", [:], [], 40, 120),
            node("report", "createMarkdownReport", ["path": "{{input.output}}/Screen Report.md", "title": "Screen Report", "content": "{{text.text}}"], ["text"], 340, 120),
        ]),
    ]
}

extension JSONValue: ExpressibleByStringLiteral {
    init(stringLiteral value: String) { self = .string(value) }
}
