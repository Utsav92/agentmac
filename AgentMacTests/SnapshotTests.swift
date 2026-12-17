import AppKit
import SwiftData
import SwiftUI
import Testing
@testable import AgentMac

/// Renders the main screens offscreen for visual review. Opt-in: TEST_RUNNER_AGENTMAC_SNAPSHOTS=<output dir> Scripts/test.sh
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["AGENTMAC_SNAPSHOTS"] != nil))
struct SnapshotTests {
    @Test func renderScreens() async throws {
        let out = URL(filePath: ProcessInfo.processInfo.environment["AGENTMAC_SNAPSHOTS"]!)
        let t = TempDir()
        let deps = try DependencyContainer(paths: AppPaths(root: t.url.appending(path: ".appdata")), keys: StaticKeyProvider())
        let app = AppModel(deps: deps)
        func shot(_ name: String, _ view: some View, _ size: CGSize = .init(width: 960, height: 700)) async throws {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .dark).tint(Theme.accent))
            let w = NSWindow(contentRect: NSRect(origin: .init(x: -20000, y: -20000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentView = host
            w.orderBack(nil)
            try await Task.sleep(for: .milliseconds(900))
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try #require(rep.representation(using: .png, properties: [:])).write(to: out.appending(path: name + ".png"))
            w.close()
        }
        try await shot("home", HomeView(app: app))
        try await shot("models", ModelManagerView(model: app.models))
        try await shot("organizer", FileOrganizerView(app: app))
        try await shot("settings", SettingsView(app: app))
        t.file("work/invoice_01.pdf"); t.file("work/lecture_notes.txt"); t.file("work/screenshot_001.png")
        app.attach([t.url.appending(path: "work", directoryHint: .isDirectory)])
        app.send("Organize this folder")
        for _ in 0..<100 where app.approvalCenter.current == nil { try await Task.sleep(for: .milliseconds(100)) }
        let req = try #require(app.approvalCenter.current)
        try await shot("approval", ApprovalCard(request: req) { _ in }, .init(width: 620, height: 640))
        app.approvalCenter.resolve(.allowOnce)
        for _ in 0..<100 where app.busy { try await Task.sleep(for: .milliseconds(100)) }
        app.section = .chat
        try await shot("chat", ChatView(app: app).modelContainer(deps.container))
        app.pendingPlan = AgentPlan(goal: "Copy the quarterly report into Archive", steps: [.init(id: "copy", tool: "copyFile", arguments: ["source": .string(t.path + "/work/missing.pdf"), "destination": .string(t.path + "/work/copy.pdf")])])
        app.pendingScope = ResourceScope(writeRoots: [t.path + "/work"])
        app.runPendingPlan()
        for _ in 0..<100 where app.busy { if app.approvalCenter.current != nil { app.approvalCenter.resolve(.allowOnce) }; try await Task.sleep(for: .milliseconds(100)) }
        try await shot("activity", ActivityView(app: app).modelContainer(deps.container), .init(width: 960, height: 300))
    }
}
