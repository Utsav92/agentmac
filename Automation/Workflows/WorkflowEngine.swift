import Foundation

struct WorkflowRunResult: Sendable {
    var statuses: [String: String] = [:]
    var outputs: [String: ToolArguments] = [:]
    var error: String?
    var taskID: UUID
}

struct WorkflowEngine: Sendable {
    var executor: ToolExecutor
    var services: ToolServices
    var coordinator: ResourceCoordinator
    var gate: PauseGate

    func run(_ w: WorkflowDefinition, inputs: ToolArguments, scope: ResourceScope,
             onStatus: @escaping @Sendable (String, String) async -> Void = { _, _ in }) async -> WorkflowRunResult {
        let taskID = UUID()
        var res = WorkflowRunResult(taskID: taskID)
        var outputs: [String: ToolArguments] = ["input": inputs]
        var locked = false
        await services.store.beginTask(id: taskID, goal: "Workflow: \(w.name)")
        do {
            try w.validate(registry: executor.registry)
            try await coordinator.acquire(taskID, roots: scope.writeRoots); locked = true
            let ctx = ToolContext(taskID: taskID, scope: scope, services: services)
            var pending = w.nodes
            var skipped = Set<String>()
            while !pending.isEmpty {
                try await gate.wait()
                let ready = pending.filter { n in n.dependsOn.allSatisfy { res.statuses[$0] != nil } }
                // Read-only nodes that are ready together run in parallel; anything else runs alone.
                let reads = try ready.filter { try executor.registry.tool($0.tool).spec.risk <= .scopedRead }
                let batch = reads.isEmpty ? Array(ready.prefix(1)) : reads
                var runnable: [WorkflowNodeDef] = []
                for n in batch {
                    let blocked = n.dependsOn.contains { skipped.contains($0) }
                    var conditionFails = false
                    if let c = n.condition {
                        let text = outputs[c.node]?["text"]?.display ?? ""
                        conditionFails = text.localizedCaseInsensitiveContains(c.contains) == c.negate
                    }
                    if blocked || conditionFails {
                        skipped.insert(n.id); res.statuses[n.id] = "skipped"; await onStatus(n.id, "skipped")
                    } else { runnable.append(n) }
                }
                let snapshot = outputs
                let done = try await withThrowingTaskGroup(of: (WorkflowNodeDef, Result<ToolArguments, any Error>).self) { group in
                    for n in runnable {
                        group.addTask {
                            await onStatus(n.id, "running")
                            do { return (n, .success(try await runNode(n, snapshot, ctx))) }
                            catch is CancellationError { throw CancellationError() }
                            catch { return (n, .failure(error)) }
                        }
                    }
                    var all: [(WorkflowNodeDef, Result<ToolArguments, any Error>)] = []
                    for try await r in group { all.append(r) }
                    return all
                }
                for (n, r) in done {
                    switch r {
                    case .success(let data):
                        outputs[n.id] = data; res.statuses[n.id] = "completed"; await onStatus(n.id, "completed")
                    case .failure(let e):
                        res.statuses[n.id] = "failed"; skipped.insert(n.id); await onStatus(n.id, "failed")
                        guard n.continueOnError else { throw e }
                    }
                }
                pending.removeAll { res.statuses[$0.id] != nil }
            }
            await services.store.updateTask(id: taskID, state: "completed", step: nil, failure: nil, checkpoint: nil)
        } catch {
            res.error = error is CancellationError ? "Cancelled." : error.localizedDescription
            await services.store.updateTask(id: taskID, state: error is CancellationError ? "cancelled" : "failed", step: nil, failure: res.error, checkpoint: nil)
        }
        if locked { await coordinator.release(taskID) }
        res.outputs = outputs
        return res
    }

    private func runNode(_ n: WorkflowNodeDef, _ outputs: [String: ToolArguments], _ ctx: ToolContext) async throws -> ToolArguments {
        func once(_ outs: [String: ToolArguments]) async throws -> ToolArguments {
            let args = try References.resolve(.object(n.arguments), outs).object ?? [:]
            let spec = try executor.registry.tool(n.tool).spec
            var attempt = 0
            while true {
                do { return try await executor.run(toolID: n.tool, arguments: args, timeout: spec.timeout, context: ctx).output.data }
                catch {
                    attempt += 1
                    guard spec.idempotent, !spec.risk.requiresApproval, attempt <= n.retries, !(error is CancellationError) else { throw error }
                }
            }
        }
        guard let loop = n.loop else { return try await once(outputs) }
        guard let items = try References.resolve(.string(loop.over), outputs).array else { throw AgentError.invalidArguments("\(n.id): loop source is not a list.") }
        guard items.count <= loop.maxIterations else { throw AgentError.precondition("\(n.id): \(items.count) items exceed the loop limit of \(loop.maxIterations).") }
        var texts: [String] = []
        for item in items {
            try await gate.wait()
            var outs = outputs
            outs["input", default: [:]]["item"] = item
            let out = try await once(outs)
            texts.append(out["text"]?.display ?? "")
        }
        return ["text": .string(texts.joined(separator: "\n\n")), "count": .number(Double(items.count))]
    }
}
