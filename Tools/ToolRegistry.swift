import Foundation

/// The fixed set of tools. There is deliberately no shell, script or "run code" tool.
struct ToolRegistry: Sendable {
    private let tools: [String: any AgentTool]
    init(_ list: [any AgentTool]) {
        tools = Dictionary(uniqueKeysWithValues: list.map { ($0.spec.id, $0) })
    }
    static let standard = ToolRegistry(FileTools.all + DocumentTools.all + ApplicationTools.all + WorkflowTools.all + OrganizerTools.all)
    var specs: [ToolSpec] { tools.values.map(\.spec).sorted { $0.id < $1.id } }
    func tool(_ id: String) throws -> any AgentTool {
        guard let t = tools[id] else { throw AgentError.unknownTool(id) }
        return t
    }
    static func validate(_ args: ToolArguments, against spec: ToolSpec) throws {
        let known = Set(spec.input.map(\.name))
        if let extra = args.keys.first(where: { !known.contains($0) }) { throw AgentError.invalidArguments("\(spec.id) has no parameter “\(extra)”.") }
        for p in spec.input {
            guard let v = args[p.name], v != .null else {
                if p.required { throw AgentError.invalidArguments("\(spec.id) requires “\(p.name)”.") }
                continue
            }
            if let s = v.string, s.hasPrefix("$") { continue }   // resolved against earlier step output at run time
            let ok = switch p.kind {
            case .string: v.string != nil
            case .stringList: v.string != nil || v.array?.allSatisfy { $0.string != nil } == true
            case .number: v.number != nil
            case .bool: v.bool != nil
            case .rows, .moves: v.array != nil
            case .json: true
            }
            if !ok { throw AgentError.invalidArguments("\(spec.id).\(p.name) should be \(p.kind.rawValue).") }
        }
    }
}
