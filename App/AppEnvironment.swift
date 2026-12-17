import AppKit
import Observation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum AppSection: String, CaseIterable, Identifiable {
    case home, chat, screen, documents, organizer, workflows, memory, activity, models, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: "Home"
        case .chat: "Conversation"
        case .screen: "Screen Intelligence"
        case .documents: "Documents"
        case .organizer: "File Organizer"
        case .workflows: "Workflows"
        case .memory: "Memory"
        case .activity: "Activity"
        case .models: "Models"
        case .settings: "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .home: "house"
        case .chat: "bubble.left.and.text.bubble.right"
        case .screen: "macwindow.on.rectangle"
        case .documents: "doc.text.magnifyingglass"
        case .organizer: "folder.badge.gearshape"
        case .workflows: "point.3.connected.trianglepath.dotted"
        case .memory: "brain"
        case .activity: "clock.arrow.circlepath"
        case .models: "cpu"
        case .settings: "gearshape"
        }
    }
}

struct ChatItem: Identifiable {
    var id = UUID()
    var role: ChatTurn.Role
    var text: String
    var attachments: [String] = []
    var citations: [Citation] = []
    var isError = false
}

struct RunningTask {
    struct StepRow: Identifiable { var id: String; var tool: String; var status: String; var detail: String }
    var goal: String
    var state: AgentState = .planning
    var steps: [StepRow]
    var startedAt = Date.now
    var paused = false
}

/// Root observable state shared by the workspace, command palette, menu bar and overlay.
@MainActor @Observable
final class AppModel {
    let deps: DependencyContainer
    let permissions: PermissionManager
    let approvalCenter = ApprovalCenter()
    let voice = VoiceController()
    let skydive: SkydiveController
    let screen: ScreenModel
    let models: ModelsModel

    var section: AppSection
    var items: [ChatItem] = []
    var conversationID: UUID?
    var streaming: String?
    var busy = false
    var errorMessage: String?
    var attachments: [URL] = []
    var draft = ""
    var task: RunningTask?
    var pendingPlan: AgentPlan?
    var lastTaskID: UUID?
    private var work: Task<Void, Never>?

    var privateSession: Bool {
        didSet { UserDefaults.standard.set(privateSession, forKey: SettingKey.privateSession) }
    }

    init(deps: DependencyContainer) {
        self.deps = deps
        permissions = PermissionManager(context: deps.container.mainContext, retriever: deps.retriever, memory: deps.memory)
        screen = ScreenModel(router: deps.router, selection: deps.selection)
        models = ModelsModel(downloader: deps.downloader, router: deps.router, context: deps.container.mainContext)
        section = AppSection(rawValue: UserDefaults.standard.string(forKey: SettingKey.defaultSection) ?? "") ?? .home
        privateSession = UserDefaults.standard.bool(forKey: SettingKey.privateSession)
        let downloader = deps.downloader
        skydive = SkydiveController(router: deps.router) { id in
            guard let m = ModelCatalog.find(id), m.kind == .speech, downloader.isInstalled(m) else { return nil }
            return downloader.directory(m)
        }
        voice.modelDirectory = { id in
            guard let m = ModelCatalog.find(id), m.kind == .speech, downloader.isInstalled(m) else { return nil }
            return downloader.directory(m)
        }
    }

    var context: ModelContext { deps.container.mainContext }

    func newConversation() {
        cancel()
        items = []; conversationID = nil; attachments = []; pendingPlan = nil; draft = ""
        section = .chat
    }
    func open(_ c: Conversation) {
        cancel()
        conversationID = c.id
        items = c.messages.sorted { $0.createdAt < $1.createdAt }.map {
            ChatItem(role: ChatTurn.Role(rawValue: $0.role) ?? .assistant, text: $0.content, attachments: $0.attachmentReferences, citations: $0.citations)
        }
        section = .chat
    }
    func delete(_ c: Conversation) {
        if c.id == conversationID { newConversation() }
        context.delete(c); try? context.save()
    }

    func attach(_ urls: [URL]) {
        for u in urls where !attachments.contains(u) { attachments.append(u) }
    }
    func pickAttachments() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true; p.canChooseDirectories = true
        p.message = "Choose files to read, or a folder to work in."
        if p.runModal() == .OK { attach(p.urls) }
    }
    static func pickFolder(_ message: String) -> URL? {
        let p = NSOpenPanel()
        p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true
        p.message = message
        return p.runModal() == .OK ? p.url : nil
    }

    static func pickItemToOpen(_ kind: OpenRequest.FileKind) -> URL? {
        let p = NSOpenPanel()
        p.canChooseFiles = kind != .folder; p.canChooseDirectories = kind == .folder
        switch kind {
        case .image: p.allowedContentTypes = [.image]; p.message = "Choose the image to open."
        case .pdf: p.allowedContentTypes = [.pdf]; p.message = "Choose the PDF to open."
        case .folder: p.message = "Choose the folder to open."
        case .any: p.message = "Choose the file to open."
        }
        NSApp.activate()
        return p.runModal() == .OK ? p.url : nil
    }

    private func append(_ item: ChatItem) {
        items.append(item)
        guard !privateSession else { return }
        let conv: Conversation
        if let id = conversationID, let c = try? context.fetch(FetchDescriptor<Conversation>(predicate: #Predicate { $0.id == id })).first { conv = c }
        else {
            conv = Conversation(title: String(item.text.prefix(60)))
            context.insert(conv); conversationID = conv.id
        }
        let m = Message(role: item.role.rawValue, content: item.text, attachments: item.attachments, citations: item.citations)
        context.insert(m); m.conversation = conv
        conv.updatedAt = .now
        try? context.save()
    }

    func cancel() {
        work?.cancel(); work = nil
        approvalCenter.rejectAll()
        _ = voice.cancel()
        if skydive.phase == .working { skydive.stopTask() }
        busy = false; streaming = nil
    }
    /// Emergency stop: cancels the task, rejects open approvals and invalidates issued tokens.
    func stopEverything() {
        cancel()
        let approvals = deps.approvals
        Task { await approvals.revokeAll() }
    }
    func togglePause() {
        guard task != nil else { return }
        task?.paused.toggle()
        let gate = deps.gate, p = task?.paused ?? false
        Task { await gate.set(p) }
    }

    /// The composer's Enter button: while listening it stops the mic first, then sends what was heard.
    func pressEnter() {
        if voice.recording { voice.finish() } else { send() }
    }

    func send(_ raw: String? = nil) {
        let text = (raw ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        let files = attachments
        draft = ""; attachments = []; errorMessage = nil; pendingPlan = nil
        section = .chat
        append(.init(role: .user, text: text, attachments: files.map(\.lastPathComponent)))
        busy = true
        work = Task {
            do { try await handle(text, files) }
            catch is CancellationError { append(.init(role: .assistant, text: "Cancelled.")) }
            catch { append(.init(role: .assistant, text: error.localizedDescription, isError: true)) }
            busy = false; streaming = nil
        }
    }

    private nonisolated func tokenSink() -> @Sendable (String) async -> Void {
        { [weak self] piece in await self?.appendStream(piece) }
    }
    private func appendStream(_ s: String) { guard busy else { return }; streaming = (streaming ?? "") + s }

    private func handle(_ text: String, _ urls: [URL]) async throws {
        let isDir: (URL) -> Bool = { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        let files = urls.filter { !isDir($0) }, folder = urls.first(where: isDir)

        if let m = text.firstMatch(of: /(?i)^remember(?: this| that)?[:,]?\s+(.+)/) {
            guard UserDefaults.standard.bool(forKey: SettingKey.memoryEnabled), !privateSession else { throw AgentError.precondition("Memory is off for this session.") }
            try await deps.memory.add(String(m.1), type: .semantic, source: "You asked me to remember this in a conversation", expires: nil, box: deps.box)
            append(.init(role: .assistant, text: "Saved to Memory. You can edit or delete it there.")); return
        }
        if text.lowercased().hasPrefix("/plan ") {
            let input = PlanningInput(request: String(text.dropFirst(6)), files: files, folder: folder, outputFolder: folder, approvedApps: PermissionManager.approvedApps())
            let plan = try await TaskPlanner(router: deps.router, registry: .standard).draft(input, maxSteps: maxSteps)
            pendingPlan = plan
            pendingScope = permissions.scope(read: urls, write: folder.map { [$0] } ?? [])
            append(.init(role: .assistant, text: "I drafted a plan with \(plan.steps.count) step\(plan.steps.count == 1 ? "" : "s"). Review it below; nothing runs until you press Run, and each change still asks for approval.")); return
        }

        var intent = IntentClassifier.classify(text, attachments: files.count)
        let images = files.filter { DocumentExtractor.imageExts.contains($0.pathExtension.lowercased()) }
        if let image = images.first, files.count == 1, intent != .report, intent != .openApplication { try await screen.open(image); intent = .screen }

        switch intent {
        case .screen:
            guard screen.image != nil else {
                append(.init(role: .assistant, text: "Choose what I should look at first: open **Screen Intelligence** and select a window, or attach a screenshot.")); return
            }
            let answer = try await screen.answer(text, onToken: tokenSink())
            finishAnswer(.init(text: answer, citations: [], warnings: []))
        case .openApplication:
            var targets = urls
            let request = try OpenRequest.parse(text, apps: OpenRequest.installedApps())
            if let kind = request.file, targets.isEmpty {
                guard let picked = Self.pickItemToOpen(kind) else {
                    append(.init(role: .assistant, text: "You didn't pick anything, so I didn't open anything.")); return
                }
                targets = [picked]
            }
            let input = PlanningInput(request: text, files: targets, approvedApps: [])
            guard let plan = try TaskPlanner.template(intent, input) else { return }
            report(await execute(plan, scope: permissions.scope(read: targets, write: [])))
        case .organizeFolder, .report:
            var target = folder
            if target == nil, intent == .organizeFolder { target = Self.pickFolder("Choose the folder AgentMac should organize. You will review every move before it happens.") }
            if target == nil, intent == .report { target = Self.pickFolder("Choose where the report should be saved.") }
            let input = PlanningInput(request: text, files: files, folder: target, outputFolder: target, approvedApps: PermissionManager.approvedApps())
            guard let plan = try TaskPlanner.template(intent, input) else { return }
            let outcome = await execute(plan, scope: permissions.scope(read: urls + (target.map { [$0] } ?? []), write: target.map { [$0] } ?? []))
            report(outcome)
        case .search:
            let scope = permissions.scope(read: urls, write: [])
            for f in urls { _ = try await deps.retriever.index(root: f, scope: scope) }
            let hits = try await deps.retriever.search(text, scope: scope)
            guard !hits.isEmpty else {
                append(.init(role: .assistant, text: scope.readRoots.isEmpty ? "No folders are indexed yet. Add one in **Documents**, or attach a folder to this message." : "I found nothing matching that in your authorized, indexed files.")); return
            }
            finishAnswer(try await DocumentIntelligence(router: deps.router).answer(text, hits: hits, onToken: tokenSink()))
        case .summarize, .compare, .chat:
            if !files.isEmpty {
                finishAnswer(try await DocumentIntelligence(router: deps.router).summarize(files, instruction: text, onToken: tokenSink()))
            } else if let folder {
                let scope = permissions.scope(read: [folder], write: [])
                let readme = ((try? FileOrganizer.inventory(folder)) ?? []).filter { $0.lastPathComponent.lowercased().hasPrefix("readme") }
                guard !readme.isEmpty else { throw AgentError.precondition("That folder has no README. Attach the files you want me to read.") }
                _ = try scope.checkRead(readme[0].path(percentEncoded: false))
                finishAnswer(try await DocumentIntelligence(router: deps.router).summarize(readme, instruction: text, onToken: tokenSink()))
            } else {
                var memories: [String] = []
                if UserDefaults.standard.bool(forKey: SettingKey.memoryEnabled), !privateSession {
                    memories = MemoryRecall.relevant(to: text, in: (try? await deps.memory.all(box: deps.box)) ?? []).map(\.content)
                }
                let history = items.filter { !$0.isError }.map { ChatTurn(role: $0.role, content: $0.text) }
                let budget = await deps.router.contextBudgetChars()
                let out = try await deps.router.complete(PromptBuilder.chat(history: history, memories: memories, budgetChars: budget), onToken: tokenSink())
                finishAnswer(.init(text: out, citations: [], warnings: []))
            }
        }
    }

    private func finishAnswer(_ a: GroundedAnswer) {
        var text = a.text
        if !a.warnings.isEmpty { text += "\n\n**Coverage notes**\n" + a.warnings.map { "- \($0)" }.joined(separator: "\n") }
        streaming = nil
        append(.init(role: .assistant, text: text, citations: a.citations))
        if UserDefaults.standard.bool(forKey: SettingKey.speakResponses) { voice.speaker.speak(a.text) }
        deps.log("answer", "Generated a response with \(a.citations.count) sources")
    }

    var pendingScope = ResourceScope()
    var maxSteps: Int { max(1, UserDefaults.standard.integer(forKey: SettingKey.maxSteps)) }

    func runPendingPlan() {
        guard let plan = pendingPlan, !busy else { return }
        pendingPlan = nil; busy = true
        let scope = pendingScope
        work = Task {
            report(await execute(plan, scope: scope))
            busy = false
        }
    }

    /// Continues an interrupted task from its checkpoint. Completed steps are skipped; every remaining change asks for approval again.
    func resume(taskID: UUID) {
        guard !busy else { return }
        busy = true; section = .chat
        work = Task {
            defer { busy = false }
            do {
                let c = try await deps.store.resumableCheckpoint(id: taskID)
                let scope = ResourceScope(readRoots: c.readRoots ?? [], writeRoots: c.writeRoots ?? [])
                append(.init(role: .assistant, text: "Resuming: \(c.plan.goal)"))
                report(await execute(c.plan, scope: scope, taskID: taskID, resume: c))
            } catch { append(.init(role: .assistant, text: error.localizedDescription, isError: true)) }
        }
    }

    private func report(_ o: TaskOutcome) {
        switch o.state {
        case .completed: append(.init(role: .assistant, text: o.finalText + "\n\n*Completed and verified · \(o.completedSteps.count) step\(o.completedSteps.count == 1 ? "" : "s"). File changes can be undone from Activity.*"))
        case .cancelled: append(.init(role: .assistant, text: o.error ?? "Cancelled."))
        default: append(.init(role: .assistant, text: o.error ?? "The task failed.", isError: true))
        }
    }

    /// Runs a validated plan through the execution engine while publishing progress to the UI.
    func execute(_ plan: AgentPlan, scope: ResourceScope, taskID id: UUID = UUID(), resume: Checkpoint? = nil) async -> TaskOutcome {
        var plan = plan
        let limit = UserDefaults.standard.double(forKey: SettingKey.stepTimeout)
        if limit > 0 { for i in plan.steps.indices where plan.steps[i].tool != "moveApprovedFiles" { plan.steps[i].timeout = min(plan.steps[i].timeout, limit) } }
        task = RunningTask(goal: plan.goal, steps: plan.steps.map { .init(id: $0.id, tool: $0.tool, status: resume?.outputs[$0.id] == nil ? "pending" : "completed earlier", detail: $0.expectedResult) })
        WindowManager.shared.showOverlay(self)
        let engine = deps.engine(presenter: OpeningPresenter(base: approvalCenter), maxSteps: maxSteps)
        lastTaskID = id
        let outcome = await engine.run(plan, scope: scope, taskID: id, resume: resume) { [weak self] e in await self?.apply(e) }
        task = nil
        await deps.gate.set(false)
        WindowManager.shared.hideOverlay()
        return outcome
    }

    private func apply(_ e: TaskEvent) {
        func set(_ id: String, _ status: String, _ detail: String) {
            guard let i = task?.steps.firstIndex(where: { $0.id == id }) else { return }
            task?.steps[i].status = status; task?.steps[i].detail = detail
        }
        switch e {
        case .state(let s): task?.state = s
        case .stepStarted(let s): set(s.id, "running", s.expectedResult)
        case .stepFinished(let s, _, let v): set(s.id, v.status.rawValue, v.detail)
        case .stepFailed(let s, let m): set(s.id, "failed", m)
        }
    }

    func undo(taskID: UUID) async -> String {
        do {
            let ops = try await deps.store.fileOps(batch: taskID)
            let roots = Set(ops.flatMap { [$0.source, $0.destination] }.filter { !$0.isEmpty }.map { URL(filePath: $0).deletingLastPathComponent().path(percentEncoded: false) })
            let r = try await UndoCoordinator(store: deps.store).undo(batch: taskID, scope: ResourceScope(writeRoots: Array(roots)), trash: SystemTrash.move)
            deps.log("undo", "Undid \(r.undone) file operations")
            return r.summary
        } catch { return error.localizedDescription }
    }

    func startSkydive() {
        _ = voice.cancel()   // one listener at a time
        skydive.start()
    }

    func startVoice() {
        section = .chat
        voice.start(deliver: { [weak self] in self?.draft = $0 }, completion: { [weak self] in self?.send() })
    }
    func deleteAllData() async {
        stopEverything()
        for t in [Conversation.self, AgentTaskRecord.self, WorkflowRecord.self, PermissionGrant.self, ActionApproval.self, FileOperation.self, ActivityRecord.self] as [any PersistentModel.Type] {
            for obj in (try? fetchAll(t)) ?? [] { context.delete(obj) }
        }
        try? context.save()
        try? await deps.memory.clear()
        try? await deps.retriever.clear()
        permissions.reload()
        newConversation(); section = .home
    }
    private func fetchAll<T: PersistentModel>(_ t: T.Type) throws -> [any PersistentModel] { try context.fetch(FetchDescriptor<T>()) }
}
