#if DEBUG
import AppKit

/// Opens every screen of the real app, at several window sizes, to catch layout crashes that per-view tests cannot.
/// Run with Scripts/smoke.sh.
@MainActor enum LayoutSmoke {
    static func runIfRequested(_ app: AppModel) async {
        let env = ProcessInfo.processInfo.environment
        guard env["AGENTMAC_SMOKE"] != nil, env["AGENTMAC_DATA_DIR"] != nil else { return }
        func say(_ s: String) { FileHandle.standardError.write(Data("SMOKE \(s)\n".utf8)) }
        try? await Task.sleep(for: .seconds(2))
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain }) else { say("no window"); exit(2) }
        for size in [NSSize(width: 1280, height: 800), NSSize(width: 980, height: 652)] {
            window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
            for withImage in [false, true] {
                if withImage, let path = env["AGENTMAC_SMOKE_IMAGE"] { try? await app.screen.open(URL(filePath: path)) } else { app.screen.discard() }
                for section in AppSection.allCases where !withImage || section == .screen {
                    say("\(Int(size.width)) \(section.rawValue)\(withImage ? " with image" : "")")
                    app.section = section
                    try? await Task.sleep(for: .milliseconds(900))
                    say("   ok, window \(Int(window.frame.width))x\(Int(window.frame.height))")
                }
            }
        }
        if let files = env["AGENTMAC_SMOKE_FILES"], await !features(app, URL(filePath: files, directoryHint: .isDirectory), say) { exit(3) }
        say("PASSED"); exit(0)
    }

    /// The README's demo tasks, run in the real app with its real windows and sheets, on synthetic files.
    static func features(_ app: AppModel, _ files: URL, _ say: (String) -> Void) async -> Bool {
        var ok = true
        func check(_ name: String, _ passed: Bool, _ detail: String = "") {
            say("\(passed ? "PASS" : "FAIL") \(name) \(detail.replacingOccurrences(of: "\n", with: " ").prefix(260))")
            if !passed { ok = false }
        }
        func finish() async {
            for _ in 0..<240 where app.busy {
                if app.approvalCenter.current != nil {
                    try? await Task.sleep(for: .milliseconds(1200))   // let the approval sheet really appear
                    app.approvalCenter.resolve(.allowOnce)
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        let fm = FileManager.default
        app.privateSession = false
        app.newConversation()
        let papers = files.appending(path: "Papers")
        app.attach(((try? fm.contentsOfDirectory(at: papers, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "pdf" })
        app.send("Summarize these three PDF documents")
        await finish()
        check("summarize 3 PDFs", app.items.last.map { $0.role == .assistant && !$0.isError && !$0.citations.isEmpty } ?? false, app.items.last?.text ?? "no reply")

        app.newConversation()
        app.attach([files.appending(path: "Downloads/screenshot_001.png")])
        app.send("What does this error message mean?")
        await finish()
        check("screenshot question", app.items.last.map { $0.role == .assistant && !$0.isError } ?? false, app.items.last?.text ?? "no reply")

        app.newConversation()
        let folder = files.appending(path: "Downloads", directoryHint: .isDirectory)
        let before = Set((try? fm.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [])
        app.attach([folder])
        app.send("Organize this folder")
        await finish()
        let after = Set((try? fm.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [])
        check("organize folder with approval", after != before && app.items.last?.isError == false, app.items.last?.text ?? "no reply")
        if let id = app.lastTaskID {
            let summary = await app.undo(taskID: id)
            let restored = Set((try? fm.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [])
            check("undo", before.isSubset(of: restored), summary)
        }
        WindowManager.shared.togglePalette()
        try? await Task.sleep(for: .seconds(2))
        check("command palette opens", NSApp.windows.contains { $0 is NSPanel && $0.isVisible })
        WindowManager.shared.hidePalette()
        return ok
    }
}
#endif
