import Foundation
import Testing
@testable import AgentMac

/// Opt-in: TEST_RUNNER_AGENTMAC_SKYDIVE=1. Runs real local models against a simulated Notes.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGENTMAC_SKYDIVE"] == "1"), .serialized)
struct SkydiveModelTests {
    actor FakeNotes: SkyDriving {
        var body: String?
        func open(app name: String) async throws -> String {
            guard name.lowercased().contains("notes") else { throw AgentError.precondition("no such app") }
            return "com.apple.Notes"
        }
        func look(bundleID: String) async throws -> SkyScreen {
            var e = [SkyElement(id: 1, role: "AXButton", label: "New Note"), SkyElement(id: 2, role: "AXTextField", label: "Search"), SkyElement(id: 3, role: "AXButton", label: "Delete")]
            var focused: SkyElement?
            if let body { let t = SkyElement(id: 4, role: "AXTextArea", label: "Note body", value: body); e.append(t); focused = t }
            return SkyScreen(bundleID: bundleID, appName: "Notes", window: "Notes", elements: e, focused: focused)
        }
        func perform(_ a: SkyAction, on screen: SkyScreen) async throws {
            switch a {
            case .click(1), .key("cmd+n"): body = ""
            case .type(4, let t): body = (body ?? "") + t
            default: break
            }
        }
    }
    actor Arranger: SkyDriving {
        var asked: [[String]] = []
        func open(app name: String) async throws -> String { "com.example.app" }
        func look(bundleID: String) async throws -> SkyScreen { SkyScreen(bundleID: bundleID, appName: "App", window: "", elements: [], focused: nil) }
        func perform(_ a: SkyAction, on screen: SkyScreen) async throws {}
        func arrange(apps names: [String]) async throws -> [String] { asked.append(names); return names.isEmpty ? ["Safari", "Notes"] : names }
    }
    @Test(arguments: ["Split the screen between Safari and Notes", "put Chrome and Notes side by side", "open multiple windows split on one screen", "show Safari, Notes and Music on one screen"])
    func splitsTheScreen(_ task: String) async throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: ".build/models-app")
        let router = ModelRouter(downloader: ModelDownloader(root: root), extraModelDirs: ["qwen3-4b": root.appending(path: "qwen3-4b")])
        let driver = Arranger()
        var agent = SkydiveAgent(driver: driver, think: { try await SkydiveController.think(router, $0) }, confirm: { _ in false }, status: { _ in })
        agent.askEveryStep = { false }; agent.maxSteps = 6
        let said = try await agent.run(task)
        let asked = await driver.asked
        print("SKY \(task) -> \(asked) | \(said)")
        #expect(asked.count == 1, "should arrange exactly once for: \(task)")
        await router.unloadAll()
    }
    @Test(arguments: ["qwen3-4b"])
    func writesAShoppingList(_ id: String) async throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: ".build/models-app")
        let router = ModelRouter(downloader: ModelDownloader(root: root), extraModelDirs: ["qwen3-4b": root.appending(path: "qwen3-4b")])
        let model = try await router.provider(id: id)
        try await model.loadModel()
        let notes = FakeNotes(), start = Date.now
        var agent = SkydiveAgent(driver: notes, think: { turns in
            var out = ""
            for try await p in model.stream(turns, options: .init(temperature: 0.1, topP: 0.9, maxTokens: 160)) { out += p }
            print("SKY \(id) <- \(out.replacingOccurrences(of: "\n", with: " "))")
            return out
        }, confirm: { q in print("SKY \(id) asked: \(q)"); return false }, status: { _ in })
        agent.approved = { ["com.apple.Notes"] }; agent.blocked = { [] }; agent.askEveryStep = { false }; agent.maxSteps = 12
        let said = try await agent.run("Open Notes and write a shopping list: milk, eggs and bread")
        let body = await notes.body ?? ""
        print("SKY \(id) result in \(Int(Date.now.timeIntervalSince(start)))s: \(said) | note: \(body.replacingOccurrences(of: "\n", with: "⏎"))")
        for w in ["milk", "eggs", "bread"] { #expect(body.lowercased().contains(w), "\(id) did not write \(w)") }
        await model.unloadModel()
    }
    /// The phrasing that once ended with "Open the app first": the model must open the app itself, then reach the Delete prompt.
    @Test(arguments: ["Click Delete in the Notes app", "Click the Delete button in the Notes app"])
    func opensTheAppBeforeClicking(_ task: String) async throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: ".build/models-app")
        let router = ModelRouter(downloader: ModelDownloader(root: root), extraModelDirs: ["qwen3-4b": root.appending(path: "qwen3-4b")])
        var agent = SkydiveAgent(driver: FakeNotes(), think: { try await SkydiveController.think(router, $0) }, confirm: { q in print("SKY asked: \(q)"); return false }, status: { _ in })
        agent.approved = { ["com.apple.Notes"] }; agent.blocked = { [] }; agent.askEveryStep = { false }; agent.maxSteps = 8
        let said = try await agent.run(task)
        print("SKY \(task) -> \(said)")
        #expect(said == "Okay, I didn't do that.", "got: \(said)")
        await router.unloadAll()
    }
}
