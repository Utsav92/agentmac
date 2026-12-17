import Foundation

struct StepResult: Sendable {
    var output: ToolOutput
    var verification: Verification
}

enum StepPhase: Sendable { case validating, awaitingApproval, executing, verifying }

/// The only path from a plan step to a side effect. Order: resolve, validate, scope-check, approve, re-check, execute, verify.
struct ToolExecutor: Sendable {
    var registry: ToolRegistry
    var approvals: ApprovalManager
    var presenter: any ApprovalPresenting
    var disabledTools: @Sendable () -> Set<String> = {
        Set((UserDefaults.standard.string(forKey: SettingKey.disabledTools) ?? "").split(separator: ",").map(String.init))
    }
    var approvalTTL: TimeInterval = 300

    func run(toolID: String, arguments: ToolArguments, timeout: Double, context ctx: ToolContext,
             onPhase: @Sendable (StepPhase) async -> Void = { _ in }) async throws -> StepResult {
        let tool = try registry.tool(toolID)
        if disabledTools().contains(toolID) { throw AgentError.permissionDenied("\(tool.spec.name) is turned off in Settings → Automation.") }
        await onPhase(.validating)
        var args = arguments
        try ToolRegistry.validate(args, against: tool.spec)
        var preview = try await tool.preview(args, ctx)

        // Risk comes from the registry. Nothing in the plan or the model output can lower it.
        if tool.spec.risk.requiresApproval {
            var token: UUID?
            for _ in 0..<5 where token == nil {
                await onPhase(.awaitingApproval)
                let request = ApprovalRequest(taskID: ctx.taskID, toolID: toolID, title: tool.spec.name, risk: tool.spec.risk, arguments: args, preview: preview)
                let decision = await presenter.decide(request)
                try Task.checkCancellation()
                switch decision {
                case .reject:
                    await ctx.services.store.recordApproval(taskID: ctx.taskID, digest: request.digest, scope: toolID, state: "rejected", expires: .now)
                    await ctx.services.store.log("approval", "Rejected \(tool.spec.name)", success: false)
                    throw AgentError.permissionDenied("You rejected “\(tool.spec.name)”. Nothing was changed.")
                case .edited(let new):
                    args = new
                    try ToolRegistry.validate(args, against: tool.spec)
                    preview = try await tool.preview(args, ctx)
                case .allowOnce:
                    token = await approvals.issue(for: request, ttl: approvalTTL)
                    await ctx.services.store.recordApproval(taskID: ctx.taskID, digest: request.digest, scope: toolID, state: "approved", expires: Date.now.addingTimeInterval(approvalTTL))
                }
            }
            guard let token else { throw AgentError.approvalRequired }
            _ = try await tool.preview(args, ctx)   // the world may have changed while the dialog was open
            try await approvals.consume(token, taskID: ctx.taskID, toolID: toolID, arguments: args)
        }

        try Task.checkCancellation()
        await onPhase(.executing)
        let finalArgs = args
        do {
            let output = try await withTimeout(min(timeout, tool.spec.timeout), tool.spec.name) { try await tool.execute(finalArgs, ctx) }
            await onPhase(.verifying)
            let v = try await tool.verify(finalArgs, output, ctx)
            await ctx.services.store.log("tool", "\(tool.spec.name): \(v.status.rawValue)")
            return StepResult(output: output, verification: v)
        } catch {
            await ctx.services.store.log("tool", "\(tool.spec.name) failed", success: false)
            throw error
        }
    }
}

func withTimeout<T: Sendable>(_ seconds: Double, _ what: String, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { g in
        g.addTask { try await body() }
        g.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw AgentError.timeout("\(what) did not finish within \(Int(seconds)) s.")
        }
        defer { g.cancelAll() }
        return try await g.next()!
    }
}
