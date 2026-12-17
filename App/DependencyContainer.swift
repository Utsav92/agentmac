import Foundation
import SwiftData

/// Composition root. Everything long-lived is built here and injected downward.
@MainActor
final class DependencyContainer {
    let paths: AppPaths
    let container: ModelContainer
    let store: Store
    let memory: MemoryStore
    let box: SecretBox
    let downloader: ModelDownloader
    let router: ModelRouter
    let retriever: HybridRetriever
    let approvals = ApprovalManager()
    let coordinator = ResourceCoordinator()
    let gate = PauseGate()
    let selection = ScreenSelectionStore()
    let accessibility = AccessibilityEngine()

    init(paths: AppPaths = .standard(), keys: any KeyProvider = KeychainKeyProvider()) throws {
        self.paths = paths
        try paths.prepare()
        container = try Store.container(url: paths.database)
        store = Store(modelContainer: container)
        memory = MemoryStore(modelContainer: container)
        box = SecretBox(keys: keys)
        downloader = ModelDownloader(root: paths.models)
        let router = ModelRouter(downloader: downloader)
        self.router = router
        retriever = try HybridRetriever(path: paths.index.path(percentEncoded: false)) { await router.embedder() }
        Task { await router.startMonitoring() }
    }

    var services: ToolServices {
        let router = router
        return ToolServices(store: store, router: router, retriever: retriever, accessibility: accessibility, apps: WorkspaceController(), screen: selection,
            planner: { goal, _ in try await TaskPlanner(router: router, registry: .standard).draft(.init(request: goal, files: [], approvedApps: []), maxSteps: 8) },
            cancelTask: {}, trash: SystemTrash.move)
    }
    func executor(presenter: any ApprovalPresenting) -> ToolExecutor {
        let minutes = UserDefaults.standard.integer(forKey: SettingKey.approvalMinutes)
        return ToolExecutor(registry: .standard, approvals: approvals, presenter: presenter, approvalTTL: Double(max(1, minutes)) * 60)
    }
    func engine(presenter: any ApprovalPresenting, maxSteps: Int) -> ExecutionEngine {
        ExecutionEngine(executor: executor(presenter: presenter), services: services, coordinator: coordinator, gate: gate, maxSteps: maxSteps)
    }
    func workflowEngine(presenter: any ApprovalPresenting) -> WorkflowEngine {
        WorkflowEngine(executor: executor(presenter: presenter), services: services, coordinator: coordinator, gate: gate)
    }
    func log(_ type: String, _ summary: String) {
        let s = store
        Task { await s.log(type, summary) }
    }
}
