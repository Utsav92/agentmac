import Foundation
import Testing
@testable import AgentMac

@MainActor @Suite(.serialized) struct ResumeTests {
    let t = TempDir()
    func makeApp() throws -> AppModel {
        SettingKey.register()
        let app = AppModel(deps: try DependencyContainer(paths: AppPaths(root: t.url.appending(path: ".appdata")), keys: StaticKeyProvider()))
        app.privateSession = false
        return app
    }
    func drive(_ app: AppModel, answer: ApprovalDecision = .allowOnce) async throws -> [String] {
        var asked: [String] = []
        let end = Date.now.addingTimeInterval(30)
        while app.busy {
            if let r = app.approvalCenter.current { asked.append(r.toolID); app.approvalCenter.resolve(answer) }
            try #require(Date.now < end, "request did not finish")
            try await Task.sleep(for: .milliseconds(50))
        }
        return asked
    }
    /// Step 1 writes a note; step 2 copies a file that does not exist yet, so the first run fails there.
    func failHalfway(_ app: AppModel) async throws -> UUID {
        let work = t.path + "/work"
        t.file("work/.keep")
        app.pendingPlan = AgentPlan(goal: "two steps", steps: [
            .init(id: "note", tool: "createTextDocument", arguments: ["path": .string(work + "/note.txt"), "content": .string("one")]),
            .init(id: "copy", tool: "copyFile", arguments: ["source": .string(work + "/late.txt"), "destination": .string(work + "/copied.txt")], dependsOn: ["note"]),
        ])
        app.pendingScope = ResourceScope(writeRoots: [work])
        app.runPendingPlan()
        _ = try await drive(app)
        #expect(t.exists("work/note.txt") && !t.exists("work/copied.txt"))
        return try #require(app.lastTaskID)
    }

    @Test func resumesAfterRelaunchWithoutRepeatingFinishedSteps() async throws {
        let id = try await failHalfway(makeApp())
        t.file("work/late.txt", "two")
        let relaunched = try makeApp()
        relaunched.resume(taskID: id)
        let asked = try await drive(relaunched)
        #expect(!asked.contains("createTextDocument"), "the finished step must not run again")
        #expect(asked == ["copyFile"], "the remaining change must be approved again")
        #expect(t.exists("work/copied.txt"))
        #expect(relaunched.items.last?.text.contains("Completed and verified") == true)
        await #expect(throws: AgentError.self) { try await relaunched.deps.store.resumableCheckpoint(id: id) }
    }
    @Test func rejectingOnResumeChangesNothing() async throws {
        let app = try makeApp()
        let id = try await failHalfway(app)
        t.file("work/late.txt", "two")
        app.resume(taskID: id)
        _ = try await drive(app, answer: .reject)
        #expect(!t.exists("work/copied.txt"))
    }
    @Test func undoneTaskCannotBeResumed() async throws {
        let app = try makeApp()
        let id = try await failHalfway(app)
        _ = await app.undo(taskID: id)
        #expect(!t.exists("work/note.txt"))
        t.file("work/late.txt", "two")
        app.resume(taskID: id)
        let asked = try await drive(app)
        #expect(asked.isEmpty && !t.exists("work/copied.txt"))
        #expect(app.items.last?.isError == true)
    }
}

private let animals = URL(filePath: "/Library/User Pictures/Animals")

@Suite(.serialized, .enabled(if: FileManager.default.fileExists(atPath: animals.path))) struct ImageContentTests {
    @Test(arguments: ["zebra", "penguin"]) func photosAreFoundByWhatTheyShow(_ subject: String) async throws {
        let t = TempDir()
        // Neutral file names, so a hit can only come from the pixels.
        for (n, name) in ["Zebra", "Penguin"].enumerated() {
            try Data(contentsOf: animals.appending(path: name + ".heic").resolvingSymlinksInPath()).write(to: t.url.appending(path: "IMG_\(4821 + n).heic"))
        }
        let r = try HybridRetriever(path: ":memory:") { FakeEmbedder() }
        let report = try await r.index(root: t.url, scope: t.scope)
        #expect(report.indexed == 2 && report.failures.isEmpty)
        let hits = try await r.search(subject, scope: t.scope)
        let top = try #require(hits.first)
        #expect(top.text.localizedCaseInsensitiveContains(subject), "\(hits.map(\.text))")
    }
    @Test func describeFormatsLabelsAndCounts() {
        let box = CGRect(x: 0, y: 0, width: 1, height: 1)
        let s = OCREngine.describe(labels: ["grass"], objects: [.init(label: "dog", confidence: 0.9, box: box), .init(label: "person", confidence: 0.9, box: box), .init(label: "person", confidence: 0.8, box: box)])
        #expect(s == "Image content: grass. Detected objects: 1 dog, 2 person.")
        #expect(OCREngine.describe(labels: [], objects: []) == nil)
    }
}
