import Foundation

struct RetryPolicy: Codable, Hashable, Sendable {
    var maxAttempts = 1
}

struct PlanStep: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var tool: String
    var arguments: ToolArguments
    var dependsOn: [String]
    var expectedResult: String
    var timeout: Double
    var retry: RetryPolicy
    /// Whatever the planner claimed. Never used for authorization; see PolicyEngine.
    var requiresApproval: Bool?

    init(id: String, tool: String, arguments: ToolArguments = [:], dependsOn: [String] = [], expectedResult: String = "", timeout: Double = 120, retry: RetryPolicy = .init(), requiresApproval: Bool? = nil) {
        self.id = id; self.tool = tool; self.arguments = arguments; self.dependsOn = dependsOn
        self.expectedResult = expectedResult; self.timeout = timeout; self.retry = retry; self.requiresApproval = requiresApproval
    }
    enum CodingKeys: String, CodingKey { case id, tool, arguments, dependsOn, expectedResult, timeout, retry, requiresApproval }
    init(from d: any Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        tool = try c.decode(String.self, forKey: .tool)
        arguments = try c.decodeIfPresent(ToolArguments.self, forKey: .arguments) ?? [:]
        dependsOn = try c.decodeIfPresent([String].self, forKey: .dependsOn) ?? []
        expectedResult = try c.decodeIfPresent(String.self, forKey: .expectedResult) ?? ""
        timeout = try c.decodeIfPresent(Double.self, forKey: .timeout) ?? 120
        retry = try c.decodeIfPresent(RetryPolicy.self, forKey: .retry) ?? .init()
        requiresApproval = try c.decodeIfPresent(Bool.self, forKey: .requiresApproval)
    }
}

struct AgentPlan: Codable, Hashable, Sendable {
    var goal: String
    var steps: [PlanStep]
}
