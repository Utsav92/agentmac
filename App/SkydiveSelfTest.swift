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
            think: { turns in
                let r = try await SkydiveController.think(router, turns)
                print("SKYTRACE screen: \(turns.last?.content.replacingOccurrences(of: "\n", with: " | ") ?? "")\nSKYTRACE reply: \(r)"); fflush(stdout)
                return r
            },
            confirm: { q in print("SKYTRACE asked: \(q)"); return false },
            status: { _ in })
        agent.askEveryStep = { false }; agent.maxSteps = 10
        do {
            let said = try await agent.run("Open Fixture, type banana into the Name field, then click Export")
            let screen = try await SkydiveDriver().look(bundleID: id)
            let typed = screen.elements.contains { $0.isText && $0.value.lowercased().contains("banana") }
            say("agent said: \(said)\n\(screen.described)\n\(typed ? "PASS typed into the field" : "FAIL the field does not contain the text")")
        } catch { say("FAIL \(error.localizedDescription)") }
        if let second = ProcessInfo.processInfo.environment["AGENTMAC_SKYDIVE_SECOND"].map({ URL(filePath: $0) }),
           let id2 = Bundle(url: second)?.bundleIdentifier, let other = try? await NSWorkspace.shared.openApplication(at: second, configuration: .init()) {
            try? await Task.sleep(for: .seconds(2))
            do {
                _ = try await SkydiveDriver().tile(bundleIDs: [id, id2])
                func frame(_ pid: pid_t) -> CGRect {
                    var w: CFTypeRef?, p: CFTypeRef?, s: CFTypeRef?
                    var r = CGRect.zero
                    guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXMainWindowAttribute as CFString, &w) == .success, let w else { return r }
                    let win = w as! AXUIElement
                    if AXUIElementCopyAttributeValue(win, kAXPositionAttribute as CFString, &p) == .success, let p { AXValueGetValue(p as! AXValue, .cgPoint, &r.origin) }
                    if AXUIElementCopyAttributeValue(win, kAXSizeAttribute as CFString, &s) == .success, let s { AXValueGetValue(s as! AXValue, .cgSize, &r.size) }
                    return r
                }
                let a = frame(target.processIdentifier), b = frame(other.processIdentifier)
                let good = a.width > 500 && abs(a.width - b.width) < 40 && abs(a.maxX - b.minX) < 40
                say("left \(a)  right \(b)\n\(good ? "PASS two windows split side by side" : "FAIL windows are not side by side")")
            } catch { say("FAIL split: \(error.localizedDescription)") }
            other.terminate()
        }
        UserDefaults.standard.set(saved, forKey: "automation.approvedApps")
        target.terminate()
        finish()
    }
}
#endif
