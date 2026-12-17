import AppKit

struct AppInfo: Sendable, Identifiable, Hashable {
    var id: String
    var name: String
}

protocol ApplicationControlling: Sendable {
    @MainActor func open(bundleID: String) async throws
    @MainActor func activate(bundleID: String) async throws
    @MainActor func open(file: URL) async throws
    @MainActor func runShortcut(named: String) async throws
    @MainActor func isRunning(bundleID: String) -> Bool
    @MainActor func frontmostBundleID() -> String?
}

struct WorkspaceController: ApplicationControlling {
    @MainActor func open(bundleID: String) async throws {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { throw AgentError.precondition("No application with identifier \(bundleID) is installed.") }
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
    @MainActor func activate(bundleID: String) async throws {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { throw AgentError.precondition("\(bundleID) is not running.") }
        NSApp.yieldActivation(to: app)
        app.activate()
        try await Task.sleep(for: .milliseconds(500))
    }
    @MainActor func open(file: URL) async throws {
        guard NSWorkspace.shared.open(file) else { throw AgentError.failed("macOS could not open \(file.lastPathComponent).") }
    }
    @MainActor func runShortcut(named name: String) async throws {
        var c = URLComponents(string: "shortcuts://run-shortcut")!
        c.queryItems = [URLQueryItem(name: "name", value: name)]
        guard let url = c.url, NSWorkspace.shared.open(url) else { throw AgentError.failed("Shortcuts could not be opened.") }
    }
    @MainActor func isRunning(bundleID: String) -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
    @MainActor func frontmostBundleID() -> String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
}
