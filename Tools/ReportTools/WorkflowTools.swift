import Foundation

enum WorkflowTools {
    static let all: [any AgentTool] = [generatePlan, previewChanges, requestApproval, verifyResult, saveWorkflow, cancelWorkflow, undo]

    static func make(_ id: String, _ name: String, _ summary: String, input: [ParamSpec], risk: RiskLevel,
                     preview: @escaping @Sendable (ToolArguments, ToolContext) async throws -> ChangePreview = { _, _ in ChangePreview(summary: "") },
                     run: @escaping @Sendable (ToolArguments, ToolContext) async throws -> ToolOutput) -> Tool {
        Tool(spec: .init(id: id, name: name, summary: summary, category: .workflow, input: input, output: ["text"], capabilities: [], risk: risk),
             previewer: preview, executor: run, verifier: { _, o, _ in .ok(o.summary) })
    }

    static let generatePlan = make("generatePlan", "Generate Plan", "Draft a validated plan for a goal without running it.", input: [.req("goal")], risk: .informational) { a, c in
        let p = try await c.services.planner(try a.str("goal"), c.scope)
        return ToolOutput(summary: "Drafted \(p.steps.count) steps", data: ["text": .string(p.steps.map { "\($0.id): \($0.tool)" }.joined(separator: "\n"))])
    }
    static let previewChanges = make("previewFileChanges", "Preview Changes", "Render a proposed list of moves for review. Changes nothing.", input: [.req("moves", .moves)], risk: .informational) { a, _ in
        let lines = (a["moves"]?.array ?? []).map { "\(URL(filePath: $0["source"]?.string ?? "").lastPathComponent)  →  \(URL(filePath: $0["destination"]?.string ?? "").deletingLastPathComponent().lastPathComponent)/" }
        return ToolOutput(summary: "\(lines.count) proposed moves", data: ["text": .string(lines.joined(separator: "\n")), "moves": a["moves"] ?? .array([])])
    }
    static let requestApproval = make("requestUserApproval", "Checkpoint", "Pause the plan until the user confirms. Does not grant approval to any other step.", input: [.req("message")], risk: .reversibleChange,
        preview: { a, _ in ChangePreview(summary: try a.str("message"), consequences: "Continuing only resumes the plan. Later steps still ask for their own approval.") }) { _, _ in
        ToolOutput(summary: "User chose to continue")
    }
    static let verifyResult = make("verifyResult", "Verify Files", "Check that the given authorized paths exist.", input: [.req("paths", .stringList)], risk: .scopedRead,
        preview: { a, c in for p in try a.strings("paths") { _ = try c.scope.checkRead(p) }; return ChangePreview(summary: "Verify files") }) { a, c in
        let missing = try a.strings("paths").filter { !SafeFS.exists(try c.scope.checkRead($0)) }
        guard missing.isEmpty else { throw AgentError.verificationFailed("missing: \(missing.joined(separator: ", "))") }
        return ToolOutput(summary: "All files are present")
    }
    static let saveWorkflow = make("saveWorkflow", "Save Workflow", "Save a workflow definition to AgentMac's library.", input: [.req("name"), .req("definition")], risk: .reversibleChange,
        preview: { a, _ in
            _ = try WorkflowDefinition.decodeValidated(Data(try a.str("definition").utf8), registry: .standard)
            return ChangePreview(summary: "Save workflow “\(try a.str("name"))”", consequences: "Adds an entry to your workflow library.")
        }) { a, c in
        try await c.services.store.saveWorkflow(id: UUID(), name: try a.str("name"), definition: Data(try a.str("definition").utf8))
        return ToolOutput(summary: "Saved workflow")
    }
    static let cancelWorkflow = make("cancelWorkflow", "Cancel Workflow", "Stop the running task.", input: [], risk: .informational) { _, c in
        throw CancellationError()
    }
    static let undo = make("undoSupportedAction", "Undo File Operations", "Reverse the file operations of an earlier task, skipping anything changed since.", input: [.req("taskID")], risk: .reversibleChange,
        preview: { a, c in
            guard let id = UUID(uuidString: try a.str("taskID")) else { throw AgentError.invalidArguments("taskID must be a UUID.") }
            let ops = try await c.services.store.fileOps(batch: id).filter { $0.undoState == "available" }
            guard !ops.isEmpty else { throw AgentError.precondition("That task has nothing left to undo.") }
            return ChangePreview(summary: "Undo \(ops.count) file operations", items: ops.map { .init(before: $0.destination, after: $0.source.isEmpty ? "Trash" : $0.source) }, consequences: "Files return to their earlier locations. Created files go to the Trash.")
        }) { a, c in
        let r = try await UndoCoordinator(store: c.services.store).undo(batch: UUID(uuidString: try a.str("taskID"))!, scope: c.scope, trash: c.services.trash)
        return ToolOutput(summary: r.summary, data: ["text": .string(r.summary)])
    }
}
