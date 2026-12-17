import AppKit
import ApplicationServices
import Testing
@testable import AgentMac

private let fixtureURL = Bundle.main.bundleURL.deletingLastPathComponent().appending(path: "AXFixture.app")
private var fixtureReady: Bool { AXIsProcessTrusted() && FileManager.default.fileExists(atPath: fixtureURL.path) }

/// Drives the AXFixture app for real. Needs Accessibility access for the test host, so it is skipped until that is granted.
@Suite(.serialized, .enabled(if: fixtureReady, "Build the AXFixture scheme and grant AgentMac Accessibility access to run these"))
struct AccessibilityFixtureTests {
    let id = "dev.agentmac.AXFixture"
    @Test func readPressTypeVerify() async throws {
        let saved = UserDefaults.standard.stringArray(forKey: "automation.approvedApps")
        UserDefaults.standard.set([id], forKey: "automation.approvedApps")
        let app = try await NSWorkspace.shared.openApplication(at: fixtureURL, configuration: .init())
        defer { app.terminate(); UserDefaults.standard.set(saved, forKey: "automation.approvedApps") }
        try await Task.sleep(for: .seconds(2))
        let ax = AccessibilityEngine()
        let before = try await ax.snapshot(bundleID: id)
        #expect(before.nodes.contains { $0.role == "AXButton" && $0.title == "Export" })
        #expect(!before.compact.contains("do-not-read") && !before.nodes.contains { $0.title == "Vault" })
        let r = try await ax.press(bundleID: id, role: "AXButton", title: "Export")
        #expect(r.before != r.after)
        #expect(try await ax.setText(bundleID: id, role: "AXTextField", title: "Name", text: "Quarterly") == "Quarterly")
        await #expect(throws: AgentError.self) { try await ax.press(bundleID: id, role: "AXButton", title: "No Such Button") }
    }
}
