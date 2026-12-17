import Foundation

enum TaskEvent: Sendable {
    case state(AgentState)
    case stepStarted(PlanStep)
    case stepFinished(PlanStep, ToolOutput, Verification)
    case stepFailed(PlanStep, String)
}

struct Checkpoint: Codable, Sendable {
    var plan: AgentPlan
    var outputs: [String: ToolArguments]
    /// The folders and files the task was allowed to touch. Needed to resume after a relaunch.
    var readRoots: [String]?
    var writeRoots: [String]?
}

struct TaskOutcome: Sendable {
    var taskID: UUID
    var state: AgentState
    var outputs: [String: ToolArguments]
    var completedSteps: [String]
    var error: String?
    var finalText: String
}

/// Prevents two tasks from writing under overlapping roots at the same time.
actor ResourceCoordinator {
    private var held: [UUID: [String]] = [:]
    func acquire(_ id: UUID, roots: [String]) throws {
        let mine = roots.compactMap(ResourceScope.canonical)
        for other in held.values {
            for a in mine where other.contains(where: { ResourceScope.isInside(a, $0) || ResourceScope.isInside($0, a) }) {
                throw AgentError.conflict("another task is already changing files in \(URL(filePath: a).lastPathComponent). Wait for it to finish or cancel it.")
            }
        }
        held[id] = mine
    }
    func release(_ id: UUID) { held[id] = nil }
}

actor PauseGate {
    private var paused = false
    func set(_ p: Bool) { paused = p }
    func wait() async throws {
        while paused { try await Task.sleep(for: .milliseconds(150)) }
        try Task.checkCancellation()
    }
}

struct ExecutionEngine: Sendable {
    var executor: ToolExecutor
    var services: ToolServices
    var coordinator: ResourceCoordinator
    var gate: PauseGate
    var maxSteps: Int = 20

    /// Runs a plan to a terminal state. Never throws: failures and cancellation are reported in the outcome.
    func run(_ plan: AgentPlan, scope: ResourceScope, taskID: UUID = UUID(), resume: Checkpoint? = nil,
             events: @escaping @Sendable (TaskEvent) async -> Void = { _ in }) async -> TaskOutcome {
        let sm = AgentStateMachine { await events(.state($0)) }
        let store = services.store
        var outputs = resume?.outputs ?? [:]
        var completed = Array(outputs.keys)
        var current: PlanStep?
        var finalText = ""
        func checkpoint(_ outputs: [String: ToolArguments]) -> Data? {
            try? JSONEncoder().encode(Checkpoint(plan: plan, outputs: outputs, readRoots: scope.readRoots, writeRoots: scope.writeRoots))
        }
        if resume == nil { await store.beginTask(id: taskID, goal: plan.goal) }
        // Written before the first step, so a task that dies in step one can still be resumed.
        await store.updateTask(id: taskID, state: "executing", step: nil, failure: nil, checkpoint: checkpoint(outputs))
        var locked = false
        do {
            for s: AgentState in [.receivingInput, .collectingContext, .analyzing, .planning, .validating] { try await sm.move(to: s) }
            let ordered = try PlanValidator.validate(plan, registry: executor.registry, maxSteps: maxSteps)
            let writes = try ordered.contains { try executor.registry.tool($0.tool).spec.risk >= .reversibleChange }
            if writes { try await coordinator.acquire(taskID, roots: scope.writeRoots); locked = true }
            let ctx = ToolContext(taskID: taskID, scope: scope, services: services)
            for step in ordered where outputs[step.id] == nil {
                try await gate.wait()
                current = step
                await events(.stepStarted(step))
                await store.recordStep(taskID: taskID, step: step, state: "executing", summary: "")
                let args = try References.resolve(.object(step.arguments), outputs).object ?? [:]
                let spec = try executor.registry.tool(step.tool).spec
                var attempt = 0
                var result: StepResult
                while true {
                    attempt += 1
                    do {
                        result = try await executor.run(toolID: step.tool, arguments: args, timeout: step.timeout, context: ctx) { phase in
                            switch phase {
                            case .validating: break
                            case .awaitingApproval: if await sm.state == .validating { try? await sm.move(to: .awaitingApproval) }
                            case .executing: try? await sm.move(to: .executing)
                            case .verifying: try? await sm.move(to: .observing); try? await sm.move(to: .verifying)
                            }
                        }
                        break
                    } catch {
                        // Retry only idempotent read-level tools. Anything that may have changed state is not repeated.
                        let retryable = spec.idempotent && !spec.risk.requiresApproval && !(error is CancellationError) && attempt < step.retry.maxAttempts
                        guard retryable else { throw error }
                        try await sm.move(to: .recovering); try await sm.move(to: .validating)
                    }
                }
                outputs[step.id] = result.output.data
                completed.append(step.id)
                if let t = result.output.data["text"]?.string { finalText = t } else { finalText = result.output.summary }
                await store.recordStep(taskID: taskID, step: step, state: "completed", summary: result.verification.detail)
                await store.updateTask(id: taskID, state: "executing", step: step.id, failure: nil, checkpoint: checkpoint(outputs))
                await events(.stepFinished(step, result.output, result.verification))
                current = nil
                if await sm.state == .verifying { try await sm.move(to: .validating) }
            }
            try Task.checkCancellation()
            try await sm.move(to: .completed)
            if locked { await coordinator.release(taskID) }
            await store.updateTask(id: taskID, state: "completed", step: nil, failure: nil, checkpoint: nil)
            return TaskOutcome(taskID: taskID, state: .completed, outputs: outputs, completedSteps: completed, error: nil, finalText: finalText)
        } catch {
            if locked { await coordinator.release(taskID) }
            let cancelled = error is CancellationError || Task.isCancelled
            let terminal: AgentState = cancelled ? .cancelled : .failed
            try? await sm.move(to: terminal)
            var message = cancelled ? "Cancelled." : error.localizedDescription
            if !completed.isEmpty { message += " \(completed.count) of \(plan.steps.count) steps had completed before this." }
            if let c = current {
                await store.recordStep(taskID: taskID, step: c, state: terminal.rawValue, summary: message)
                await events(.stepFailed(c, message))
            }
            await store.updateTask(id: taskID, state: terminal.rawValue, step: current?.id, failure: message, checkpoint: nil)
            return TaskOutcome(taskID: taskID, state: terminal, outputs: outputs, completedSteps: completed, error: message, finalText: finalText)
        }
    }
}
