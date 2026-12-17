import Foundation
import Testing
@testable import AgentMac

@Suite struct OpenRequestTests {
    static let finder = AppInfo(id: "com.apple.finder", name: "Finder"), photos = AppInfo(id: "com.apple.Photos", name: "Photos"), notes = AppInfo(id: "com.apple.Notes", name: "Notes")
    let apps = ["finder": finder, "photos": photos, "notes": notes]

    @Test(arguments: [
        ("open the finder and open a image", [finder], OpenRequest.FileKind.image),
        ("Open Finder and open an image", [finder], .image),
        ("can you open finder, then open a photo", [finder], .image),
        ("open a picture", [], .image),
        ("open this pdf", [], .pdf),
        ("open my downloads folder", [], .folder),
        ("open notes and open a file", [notes], .any),
    ])
    func appAndFile(_ text: String, _ expected: [AppInfo], _ kind: OpenRequest.FileKind) throws {
        #expect(try OpenRequest.parse(text, apps: apps) == OpenRequest(apps: expected, file: kind))
    }
    @Test(arguments: [("open the finder", [finder]), ("launch Photos", [photos]), ("open notes app please", [notes]), ("open finder and notes", [finder, notes])])
    func appsOnly(_ text: String, _ expected: [AppInfo]) throws {
        #expect(try OpenRequest.parse(text, apps: apps) == OpenRequest(apps: expected))
    }
    @Test func unknownAppIsExplained() {
        #expect(throws: AgentError.self) { try OpenRequest.parse("open flibbertigibbet", apps: apps) }
    }
    @Test func theUsersSentenceIsAnOpenRequest() {
        #expect(IntentClassifier.classify("open the finder and open a image", attachments: 0) == .openApplication)
        #expect(IntentClassifier.classify("open this screenshot", attachments: 1) == .openApplication)
        #expect(IntentClassifier.classify("What does this screenshot say?", attachments: 1) == .screen)
    }
    @Test func findsFinderOnThisMac() {
        #expect(OpenRequest.installedApps()["finder"]?.id == "com.apple.finder")
    }
    @Test func launchingDoesNotNeedTheAutomationAllowlist() throws {
        try AXPolicy.checkLaunch("com.example.a", blocked: [])
        #expect(throws: AgentError.self) { try AXPolicy.checkLaunch("com.example.a", blocked: ["com.example.a"]) }
        #expect(throws: AgentError.self) { try AXPolicy.checkLaunch("com.apple.systempreferences", blocked: []) }
        // Reading or controlling the app still does.
        #expect(throws: AgentError.self) { try AXPolicy.check("com.example.a", approved: [], blocked: []) }
    }
    @Test func launchingStillAsksFirst() async throws {
        let t = TempDir(), h = try Harness(t, decisions: [.reject])
        let plan = AgentPlan(goal: "", steps: [.init(id: "a", tool: "openApplication", arguments: ["bundleID": .string("com.apple.finder")])])
        let out = await h.engine.run(plan, scope: t.scope)
        #expect(out.state != .completed)
    }
}
