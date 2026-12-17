import Foundation

struct PlanningInput: Sendable {
    var request: String
    var files: [URL]
    var folder: URL?
    var outputFolder: URL?
    var approvedApps: [AppInfo]
}

struct TaskPlanner: Sendable {
    let router: ModelRouter
    let registry: ToolRegistry

    static func path(_ u: URL) -> JSONValue { .string(u.path(percentEncoded: false)) }

    /// Template plans for the common intents; no model involvement, so they are predictable and fast.
    static func template(_ intent: Intent, _ input: PlanningInput) throws -> AgentPlan? {
        let paths = JSONValue.array(input.files.map(path))
        switch intent {
        case .organizeFolder:
            guard let f = input.folder else { throw AgentError.precondition("Choose the folder you want organized (attach it, or use File Organizer).") }
            return AgentPlan(goal: input.request, steps: [
                .init(id: "step-1", tool: "classifyDocuments", arguments: ["folder": path(f)], expectedResult: "Suggested groups generated"),
                .init(id: "step-2", tool: "previewFileChanges", arguments: ["moves": .string("$step-1.moves")], dependsOn: ["step-1"], expectedResult: "Reviewable change list"),
                .init(id: "step-3", tool: "moveApprovedFiles", arguments: ["moves": .string("$step-2.moves")], dependsOn: ["step-2"], expectedResult: "Approved files moved", timeout: 600),
            ])
        case .summarize, .compare:
            return AgentPlan(goal: input.request, steps: [
                .init(id: "step-1", tool: intent == .compare ? "compareDocuments" : "summarizeDocument", arguments: ["paths": paths, "instruction": .string(input.request)], expectedResult: "Answer with source references", timeout: 300),
            ])
        case .report:
            guard let out = input.outputFolder else { throw AgentError.precondition("Choose a destination folder for the report.") }
            let dest = SafeFS.available(out.appending(path: "AgentMac Report.md"))
            return AgentPlan(goal: input.request, steps: [
                .init(id: "step-1", tool: "summarizeDocument", arguments: ["paths": paths, "instruction": .string(input.request)], expectedResult: "Grounded report text", timeout: 300),
                .init(id: "step-2", tool: "createMarkdownReport", arguments: ["path": path(dest), "title": .string("Report"), "content": .string("{{step-1.text}}")], dependsOn: ["step-1"], expectedResult: "Report saved and read back"),
            ])
        case .search:
            return AgentPlan(goal: input.request, steps: [.init(id: "step-1", tool: "searchIndexedFiles", arguments: ["query": .string(input.request)], expectedResult: "Matching passages")])
        case .openApplication:
            let request = try OpenRequest.parse(input.request, apps: OpenRequest.installedApps())
            var steps: [PlanStep] = []
            func add(_ tool: String, _ args: ToolArguments, _ expected: String) {
                let previous = steps.last.map { [$0.id] } ?? []
                steps.append(.init(id: "step-\(steps.count + 1)", tool: tool, arguments: args, dependsOn: previous, expectedResult: expected, timeout: 30))
            }
            for app in request.apps { add("openApplication", ["bundleID": .string(app.id)], "\(app.name) is running") }
            for f in (input.files + (input.folder.map { [$0] } ?? [])).prefix(5) { add("openAuthorizedFile", ["path": path(f)], "\(f.lastPathComponent) is opened") }
            guard !steps.isEmpty else { throw AgentError.precondition("Tell me what to open: an app name, or attach the file.") }
            return AgentPlan(goal: input.request, steps: steps)
        case .screen, .chat: return nil
        }
    }

    /// Model-drafted plan for requests no template covers. The planner sees the user's words and file *names* only.
    func draft(_ input: PlanningInput, maxSteps: Int) async throws -> AgentPlan {
        let tools = registry.specs.filter { $0.category != .workflow }.map { s in
            "- \(s.id)(\(s.input.map { "\($0.name)\($0.required ? "" : "?"): \($0.kind.rawValue)" }.joined(separator: ", "))) — \(s.summary)"
        }.joined(separator: "\n")
        let files = input.files.map { $0.path(percentEncoded: false) }.joined(separator: "\n")
        let system = """
        You convert a user request into a JSON plan for a desktop assistant. Output only JSON, no prose, in this shape:
        {"goal":"...","steps":[{"id":"step-1","tool":"toolId","arguments":{},"dependsOn":[],"expectedResult":"..."}]}
        Use only these tools:
        \(tools)
        A later step can use earlier output with "{{step-1.text}}" and must list that step in dependsOn. Use at most \(min(maxSteps, 8)) steps.
        """
        let user = "Request: \(input.request)\n" + (files.isEmpty ? "" : PromptBuilder.wrapUntrusted(files, kind: "ATTACHED FILE PATHS")) + (input.outputFolder.map { "\nNew files go in: \($0.path(percentEncoded: false))" } ?? "")
        var turns: [ChatTurn] = [.init(role: .system, content: system), .init(role: .user, content: user)]
        var lastError = ""
        for _ in 0..<2 {
            let raw = try await router.complete(turns, options: .init(temperature: 0, maxTokens: 700))
            do {
                let plan = try Self.decode(raw)
                _ = try PlanValidator.validate(plan, registry: registry, maxSteps: maxSteps)
                return plan
            } catch {
                lastError = error.localizedDescription
                turns += [.init(role: .assistant, content: raw), .init(role: .user, content: "That plan was rejected: \(lastError) Return corrected JSON only.")]
            }
        }
        throw AgentError.invalidPlan("the model could not produce a valid plan (\(lastError))")
    }

    static func decode(_ raw: String) throws -> AgentPlan {
        guard let a = raw.firstIndex(of: "{"), let b = raw.lastIndex(of: "}"), a < b else { throw AgentError.invalidPlan("no JSON object in the output.") }
        do { return try JSONDecoder().decode(AgentPlan.self, from: Data(raw[a...b].utf8)) }
        catch { throw AgentError.invalidPlan("the JSON does not match the plan schema.") }
    }
}
