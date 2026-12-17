import Foundation

enum PlanValidator {
    /// Returns the steps in a dependency-respecting order, or throws.
    static func validate(_ plan: AgentPlan, registry: ToolRegistry, maxSteps: Int) throws -> [PlanStep] {
        guard !plan.steps.isEmpty else { throw AgentError.invalidPlan("the plan has no steps.") }
        guard plan.steps.count <= maxSteps else { throw AgentError.invalidPlan("the plan has \(plan.steps.count) steps; the limit is \(maxSteps).") }
        var byID: [String: PlanStep] = [:]
        for s in plan.steps {
            guard byID.updateValue(s, forKey: s.id) == nil else { throw AgentError.invalidPlan("duplicate step id “\(s.id)”.") }
            let tool = try registry.tool(s.tool)
            try ToolRegistry.validate(s.arguments, against: tool.spec)
            guard (1...3).contains(s.retry.maxAttempts) else { throw AgentError.invalidPlan("retry count for \(s.id) must be between 1 and 3.") }
            guard s.timeout > 0, s.timeout <= 3600 else { throw AgentError.invalidPlan("timeout for \(s.id) is out of range.") }
        }
        for s in plan.steps {
            for d in s.dependsOn where byID[d] == nil { throw AgentError.invalidPlan("\(s.id) depends on unknown step “\(d)”.") }
            for ref in References.stepIDs(in: .object(s.arguments)) where !s.dependsOn.contains(ref) {
                throw AgentError.invalidPlan("\(s.id) uses output of “\(ref)” without declaring it as a dependency.")
            }
        }
        return try topological(plan.steps.map { ($0.id, $0.dependsOn) }).map { byID[$0]! }
    }

    static func topological(_ nodes: [(id: String, deps: [String])]) throws -> [String] {
        var remaining = Dictionary(nodes.map { ($0.id, Set($0.deps)) }, uniquingKeysWith: { a, _ in a })
        var out: [String] = []
        while !remaining.isEmpty {
            let ready = nodes.map(\.id).filter { remaining[$0]?.isEmpty == true }
            guard !ready.isEmpty else { throw AgentError.invalidPlan("the steps depend on each other in a cycle: \(remaining.keys.sorted().joined(separator: ", ")).") }
            for id in ready { remaining[id] = nil; out.append(id) }
            for k in remaining.keys { remaining[k]?.subtract(ready) }
        }
        return out
    }
}

/// `$step.key` substitutes a whole value; `{{step.key}}` interpolates into text. Substitution is single-pass,
/// so text that came from a file cannot introduce further references.
enum References {
    static func stepIDs(in value: JSONValue) -> Set<String> {
        switch value {
        case .string(let s):
            var ids = Set(s.matches(of: /\{\{([A-Za-z0-9_\-]+)\.[A-Za-z0-9_]+\}\}/).map { String($0.1) })
            if let m = s.wholeMatch(of: /\$([A-Za-z0-9_\-]+)\.[A-Za-z0-9_]+/) { ids.insert(String(m.1)) }
            ids.remove("input")
            return ids
        case .array(let a): return a.reduce(into: []) { $0.formUnion(stepIDs(in: $1)) }
        case .object(let o): return o.values.reduce(into: []) { $0.formUnion(stepIDs(in: $1)) }
        default: return []
        }
    }
    static func resolve(_ value: JSONValue, _ outputs: [String: ToolArguments]) throws -> JSONValue {
        switch value {
        case .string(let s):
            if let m = s.wholeMatch(of: /\$([A-Za-z0-9_\-]+)\.([A-Za-z0-9_]+)/) {
                guard let v = outputs[String(m.1)]?[String(m.2)] else { throw AgentError.precondition("\(s) is not available.") }
                return v
            }
            var out = "", rest = Substring(s)
            while let m = rest.firstMatch(of: /\{\{([A-Za-z0-9_\-]+)\.([A-Za-z0-9_]+)\}\}/) {
                guard let v = outputs[String(m.1)]?[String(m.2)] else { throw AgentError.precondition("\(m.0) is not available.") }
                out += rest[..<m.range.lowerBound]; out += v.display
                rest = rest[m.range.upperBound...]
            }
            return .string(out + rest)
        case .array(let a): return .array(try a.map { try resolve($0, outputs) })
        case .object(let o): return .object(try o.mapValues { try resolve($0, outputs) })
        default: return value
        }
    }
}
