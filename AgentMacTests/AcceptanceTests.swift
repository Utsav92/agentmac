import Foundation
import ImageIO
import Testing
@testable import AgentMac

/// The acceptance scenarios from the brief, driven through AppModel: the same entry points the UI calls.
@MainActor @Suite(.serialized) struct AcceptanceTests {
    let t = TempDir(), outside = TempDir()
    let app: AppModel

    init() throws {
        SettingKey.register()
        app = AppModel(deps: try DependencyContainer(paths: AppPaths(root: t.url.appending(path: ".appdata")), keys: StaticKeyProvider()))
        app.privateSession = false
    }

    /// Waits for the current request to finish, answering each approval dialog with `answer`.
    @discardableResult
    func drive(timeout: Double = 120, answer: (ApprovalRequest) -> ApprovalDecision = { _ in .reject }) async throws -> [ApprovalRequest] {
        var seen: [ApprovalRequest] = []
        let end = Date.now.addingTimeInterval(timeout)
        while app.busy {
            if let r = app.approvalCenter.current { seen.append(r); app.approvalCenter.resolve(answer(r)) }
            try #require(Date.now < end, "request did not finish")
            try await Task.sleep(for: .milliseconds(50))
        }
        return seen
    }

    @Test(.enabled(if: AppleFoundationProvider.unavailableReason == nil)) func scenario1_threePDFs() async throws {
        let pdfs = [t.pdf("solar.pdf", pages: ["Solar module prices fell 41 percent between 2021 and 2025."]),
                    t.pdf("wind.pdf", pages: ["The Northwind offshore array produced 12.4 terawatt hours last year."]),
                    t.pdf("storage.pdf", pages: ["Lithium iron phosphate batteries were chosen for four pilot substations."])]
        app.attach(pdfs)
        app.send("Summarize these three PDF documents")
        try await drive()
        let reply = try #require(app.items.last)
        #expect(reply.role == .assistant && !reply.isError, "\(reply.text)")
        #expect(!reply.citations.isEmpty && reply.citations.allSatisfy { c in pdfs.contains { $0.lastPathComponent == c.fileName } })
        #expect(Exporter.markdown(reply).contains("## Sources"))
    }

    @Test(.enabled(if: AppleFoundationProvider.unavailableReason == nil)) func scenario2_screenshotQuestion() async throws {
        let box = renderText(["Export failed", "Error 28: No space left on device"])
        let url = t.url.appending(path: "shot.png")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, box.image, nil)
        #expect(CGImageDestinationFinalize(dest))
        app.attach([url])
        app.send("What does this error message mean?")
        try await drive()
        #expect(app.screen.image != nil)
        #expect(app.screen.text.localizedCaseInsensitiveContains("No space left"))
        let reply = try #require(app.items.last)
        #expect(!reply.isError && reply.text.range(of: "(?i)space|disk|storage", options: .regularExpression) != nil, "\(reply.text)")
    }

    @Test func scenario3_organizeApproveVerifyUndo() async throws {
        t.file("work/invoice_01.pdf"); t.file("work/lecture_notes.txt"); t.file("work/screenshot_001.png")
        app.attach([t.url.appending(path: "work", directoryHint: .isDirectory)])
        app.send("Organize this folder")
        let asked = try await drive { _ in .allowOnce }
        #expect(asked.map(\.toolID) == ["moveApprovedFiles"] && asked[0].preview.items.count == 3)
        #expect(t.exists("work/Finance/invoice_01.pdf") && t.exists("work/Education/lecture_notes.txt") && t.exists("work/Screenshots/screenshot_001.png"))
        #expect(app.items.last?.text.contains("Completed and verified") == true)
        // Undo uses the real Trash for the emptied folders, inside this temp directory only.
        let summary = await app.undo(taskID: try #require(app.lastTaskID))
        #expect(t.exists("work/invoice_01.pdf") && t.exists("work/lecture_notes.txt") && t.exists("work/screenshot_001.png"), "\(summary)")
    }

    @Test func scenario3b_rejectLeavesEverythingInPlace() async throws {
        t.file("work2/invoice_02.pdf")
        app.attach([t.url.appending(path: "work2", directoryHint: .isDirectory)])
        app.send("Organize this folder")
        try await drive { _ in .reject }
        #expect(t.exists("work2/invoice_02.pdf") && !t.exists("work2/Finance"))
        #expect(app.items.last?.isError == true)
    }

    @Test(.enabled(if: AppleFoundationProvider.unavailableReason == nil)) func scenario5_reportSavedAndVerified() async throws {
        let notes = t.file("out/notes.txt", "Meeting notes. The launch moved to March 3. Priya will update the press kit.")
        app.attach([notes, t.url.appending(path: "out", directoryHint: .isDirectory)])
        app.send("Create a Markdown report from these meeting notes")
        let asked = try await drive { _ in .allowOnce }
        #expect(asked.map(\.toolID) == ["createMarkdownReport"])
        #expect(asked.first?.preview.destination == t.path + "/out/")
        let text = try String(contentsOf: t.url.appending(path: "out/AgentMac Report.md"), encoding: .utf8)
        #expect(text.hasPrefix("# Report") && text.contains("Sources"))
    }

    @Test func scenario7_outOfScopeBlocked() async throws {
        let victim = outside.file("victim.txt", "keep")
        app.pendingPlan = AgentPlan(goal: "escape", steps: [.init(id: "s", tool: "moveToTrash", arguments: ["path": p(victim)])])
        app.pendingScope = t.scope
        app.runPendingPlan()
        let asked = try await drive { _ in .allowOnce }
        #expect(asked.isEmpty, "an out-of-scope action must be refused before the user is even asked")
        #expect(SafeFS.exists(victim))
        #expect(app.items.last?.text.contains("outside the folders and files you have authorized") == true)
    }

    @Test func emergencyStopRejectsOpenApproval() async throws {
        app.pendingPlan = AgentPlan(goal: "stop me", steps: [.init(id: "s", tool: "createFolder", arguments: ["path": .string(t.path + "/never")])])
        app.pendingScope = t.scope
        app.runPendingPlan()
        for _ in 0..<100 where app.approvalCenter.current == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(app.approvalCenter.current != nil)
        app.stopEverything()
        try await Task.sleep(for: .milliseconds(600))
        #expect(!t.exists("never") && app.approvalCenter.current == nil)
    }
}
