#if DEBUG
import AppKit
import ApplicationServices

/// Developer check of the real loop against the AXFixture app: real model, real Accessibility, no user data.
/// open -n AgentMac.app --env AGENTMAC_SKYDIVE_SELFTEST=/path/to/result.txt
@MainActor
enum SkydiveSelfTest {
    struct Driver: SkyDriving {
        let real = SkydiveDriver()
        let bundleID: String
        func open(app name: String) async throws -> String { bundleID }
        func look(bundleID: String) async throws -> SkyScreen { try await real.look(bundleID: bundleID) }
        func perform(_ action: SkyAction, on screen: SkyScreen) async throws { try await real.perform(action, on: screen) }
    }

    static func runIfRequested(_ app: AppModel) async {
        guard let out = ProcessInfo.processInfo.environment["AGENTMAC_SKYDIVE_SELFTEST"] else { return }
        var lines: [String] = []
        func say(_ s: String) { lines.append(s); try? lines.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8) }
        func finish() -> Never { exit(0) }
        guard AXIsProcessTrusted() else { say("FAIL Accessibility is not granted to this build"); finish() }
        let url = Bundle.main.bundleURL.deletingLastPathComponent().appending(path: "AXFixture.app")
        guard let id = Bundle(url: url)?.bundleIdentifier, let target = try? await NSWorkspace.shared.openApplication(at: url, configuration: .init()) else { say("FAIL could not launch AXFixture"); finish() }
        try? await Task.sleep(for: .seconds(2))
        let saved = UserDefaults.standard.stringArray(forKey: "automation.approvedApps")
        UserDefaults.standard.set((saved ?? []) + [id], forKey: "automation.approvedApps")
        let router = app.deps.router
        var agent = SkydiveAgent(driver: Driver(bundleID: id),
            think: { turns in try await SkydiveController.think(router, turns) },
            confirm: { _ in false },
            status: { _ in })
        agent.askEveryStep = { false }; agent.maxSteps = 10
        do {
            let said = try await agent.run("Open Fixture, type Utsav into the Name field, then click Export")
            let screen = try await SkydiveDriver().look(bundleID: id)
            let typed = screen.elements.contains { $0.isText && $0.value.contains("Utsav") }
            say("agent said: \(said)\n\(screen.described)\n\(typed ? "PASS typed into the field" : "FAIL the field does not contain the text")")
        } catch { say("FAIL \(error.localizedDescription)") }
        UserDefaults.standard.set(saved, forKey: "automation.approvedApps")
        target.terminate()
        finish()
    }
}
#endif
