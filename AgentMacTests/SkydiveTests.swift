import Foundation
import Testing
@testable import AgentMac

@Suite struct SkydivePolicyTests {
    func screen(_ bundle: String, _ elements: [SkyElement], focused: SkyElement? = nil) -> SkyScreen {
        SkyScreen(bundleID: bundle, appName: "App", window: "w", elements: elements, focused: focused)
    }
    func eval(_ a: SkyAction, _ s: SkyScreen?) -> SkyVerdict {
        SkydivePolicy.evaluate(a, on: s, approved: s.map { [$0.bundleID] } ?? [], blocked: [], ownBundleID: "dev.agentmac.AgentMac")
    }
    func isAsk(_ v: SkyVerdict) -> Bool { if case .ask = v { true } else { false } }
    func isRefuse(_ v: SkyVerdict) -> Bool { if case .refuse = v { true } else { false } }

    @Test(arguments: ["Send", "Delete", "Move to Trash", "Buy Now", "Place Order", "Pay", "Post", "Reply All", "Empty Trash", "Subscribe", "OK", "FaceTime Video", "Get"])
    func sendingDeletingBuyingAsk(_ label: String) {
        #expect(isAsk(eval(.click(1), screen("com.apple.mail", [.init(id: 1, role: "AXButton", label: label)]))))
    }
    @Test(arguments: ["New Note", "Bold", "Back", "Albums", "Play", "Search"])
    func ordinaryClicksJustRun(_ label: String) {
        #expect(eval(.click(1), screen("com.apple.Notes", [.init(id: 1, role: "AXButton", label: label)])) == .allow)
    }
    @Test func unlabelledButtonAsks() {
        #expect(isAsk(eval(.click(1), screen("com.apple.Notes", [.init(id: 1, role: "AXButton", label: "")]))))
    }
    @Test func typingInNotesJustRuns() {
        #expect(eval(.type(1, "milk\neggs"), screen("com.apple.Notes", [.init(id: 1, role: "AXTextArea", label: "Body")])) == .allow)
    }
    @Test func lineBreakInMessagesAsks() {
        #expect(isAsk(eval(.type(1, "hi\n"), screen("com.apple.MobileSMS", [.init(id: 1, role: "AXTextField", label: "Message")]))))
    }
    @Test func returnKey() {
        let body = SkyElement(id: 1, role: "AXTextArea", label: "Body")
        #expect(eval(.key("return"), screen("com.apple.Notes", [body], focused: body)) == .allow)
        #expect(isAsk(eval(.key("return"), screen("com.apple.MobileSMS", [body], focused: body))))
        #expect(isAsk(eval(.key("return"), screen("com.apple.Safari", [body], focused: body))))
        let address = SkyElement(id: 2, role: "AXTextField", label: "Address and Search")
        #expect(eval(.key("return"), screen("com.apple.Safari", [address], focused: address)) == .allow)
        #expect(isAsk(eval(.key("return"), screen("com.apple.finder", []))))
    }
    @Test func backspaceOutsideTextAsks() {
        #expect(isAsk(eval(.key("backspace"), screen("com.apple.mail", []))))
    }
    @Test(arguments: ["cmd+q", "cmd+delete", "cmd+space", "cmd+shift+d", "cmd+return"])
    func otherShortcutsAreRefused(_ k: String) {
        #expect(isRefuse(eval(.key(k), screen("com.apple.Notes", []))))
    }
    @Test(arguments: ["com.apple.Terminal", "com.apple.systempreferences", "com.apple.Passwords", "com.apple.ScriptEditor2", "com.apple.Automator", "com.apple.dt.Xcode", "com.google.antigravity", "dev.agentmac.AgentMac"])
    func neverDriven(_ bundle: String) {
        #expect(isRefuse(eval(.click(1), screen(bundle, [.init(id: 1, role: "AXButton", label: "Run")]))))
    }
    @Test func appsOutsideTheAllowlistAreNotDriven() {
        let s = screen("com.example.other", [.init(id: 1, role: "AXButton", label: "Bold")])
        #expect(isRefuse(SkydivePolicy.evaluate(.click(1), on: s, approved: [], blocked: [], ownBundleID: "x")))
    }
    @Test func passwordFieldsAndCardNumbersAreRefused() {
        #expect(isRefuse(eval(.type(1, "hunter2"), screen("com.apple.Safari", [.init(id: 1, role: "AXTextField", label: "Password")]))))
        #expect(isRefuse(eval(.type(1, "4242 4242 4242 4242"), screen("com.apple.Safari", [.init(id: 1, role: "AXTextField", label: "Number")]))))
    }
    @Test func fullAccessAllowsUnlistedAppsButNotTerminalsOrBlockedOnes() {
        func v(_ id: String, blocked: Set<String> = []) -> SkyVerdict {
            SkydivePolicy.evaluate(.click(1), on: screen(id, [.init(id: 1, role: "AXButton", label: "Bold")]), approved: [], blocked: blocked, ownBundleID: "x", fullAccess: true)
        }
        #expect(v("com.example.new") == .allow)
        #expect(isRefuse(v("com.example.new", blocked: ["com.example.new"])))
        for id in ["com.apple.Terminal", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "com.apple.systempreferences", "com.1password.1password"] { #expect(isRefuse(v(id))) }
    }
    @Test func menus() {
        let s = screen("com.apple.finder", [])
        func v(_ t: String) -> SkyVerdict { eval(SkyAction.parse(#"{"action":"menu","path":""# + t + #""}"#)!, s) }
        #expect(v("File > New Folder") == .allow)
        #expect(v("View > as List") == .allow)
        #expect(isAsk(v("File > Move to Trash")))
        #expect(isAsk(v("Finder > Empty Trash")))
        #expect(isAsk(v("Message > Send")))
        #expect(isRefuse(v("Apple > Shut Down")))
        #expect(isRefuse(v("Finder > Services > Run Script")))
    }
    @Test func tiling() {
        let area = CGRect(x: 0, y: 25, width: 1800, height: 1000)
        #expect(SkydiveDriver.tiles(2, in: area) == [CGRect(x: 0, y: 25, width: 900, height: 1000), CGRect(x: 900, y: 25, width: 900, height: 1000)])
        #expect(SkydiveDriver.tiles(3, in: area).map(\.minX) == [0, 600, 1200])
        #expect(SkydiveDriver.tiles(4, in: area).last == CGRect(x: 900, y: 525, width: 900, height: 500))
        #expect(SkyAction.parse(#"{"action":"arrange","apps":["Safari","Notes"]}"#) == .arrange(["Safari", "Notes"]))
    }
    @Test func parsing() {
        #expect(SkyAction.parse(#"Sure! {"action":"open","app":"Notes"} then {"action":"done"}"#) == .open("Notes"))
        #expect(SkyAction.parse("```json\n{\"action\": \"type\", \"id\": \"5\", \"text\": \"a {b}\"}\n```") == .type(5, "a {b}"))
        #expect(SkyAction.parse(#"{"action":"key","key":"Cmd + N"}"#) == .key("cmd+n"))
        #expect(SkyAction.parse(#"{"action":"shell","cmd":"rm -rf ~"}"#) == nil)
        #expect(SkyAction.parse("no json here") == nil)
    }
}

@Suite struct SkydiveLoopTests {
    actor Fake: SkyDriving {
        var performed: [SkyAction] = []
        let screen: SkyScreen
        init(_ s: SkyScreen) { screen = s }
        var opened: [String] = []
        var named: String?
        func setNamed(_ n: String?) { named = n }
        func appNamed(in task: String) async -> String? { named }
        func open(app name: String) async throws -> String { opened.append(name); return screen.bundleID }
        func look(bundleID: String) async throws -> SkyScreen { screen }
        func perform(_ action: SkyAction, on screen: SkyScreen) async throws { performed.append(action) }
    }
    actor Script {
        var replies: [String]; var questions: [String] = []
        init(_ r: [String]) { replies = r }
        func next() -> String { replies.isEmpty ? #"{"action":"done","say":"ok"}"# : replies.removeFirst() }
        func asked(_ q: String) { questions.append(q) }
    }
    func run(_ replies: [String], label: String, allow: Bool, everyStep: Bool = false) async throws -> ([SkyAction], [String]) {
        let fake = Fake(SkyScreen(bundleID: "com.apple.Notes", appName: "Notes", window: "Notes", elements: [.init(id: 1, role: "AXButton", label: label)]))
        let script = Script(replies)
        var agent = SkydiveAgent(driver: fake, think: { _ in await script.next() },
                                 confirm: { q in await script.asked(q); return allow }, status: { _ in })
        agent.approved = { ["com.apple.Notes"] }; agent.blocked = { [] }; agent.askEveryStep = { everyStep }
        _ = try await agent.run("test")
        return (await fake.performed, await script.questions)
    }
    let open = #"{"action":"open","app":"Notes"}"#, click = #"{"action":"click","id":1}"#

    @Test func safeStepRunsWithoutAsking() async throws {
        let (done, asked) = try await run([open, click], label: "Bold", allow: false)
        #expect(done == [.click(1)] && asked.isEmpty)
    }
    @Test func decliningADeleteStopsIt() async throws {
        let (done, asked) = try await run([open, click], label: "Delete", allow: false)
        #expect(done.isEmpty && asked.count == 1)
    }
    @Test func allowingADeleteRunsIt() async throws {
        let (done, _) = try await run([open, click], label: "Delete", allow: true)
        #expect(done == [.click(1)])
    }
    @Test func askEveryStepSettingRestoresPrompts() async throws {
        let (done, asked) = try await run([open, click], label: "Bold", allow: false, everyStep: true)
        #expect(done.isEmpty && asked.count == 1)
    }
    @Test func aModelThatLoopsIsStopped() async throws {
        let (done, _) = try await run([open] + Array(repeating: click, count: 20), label: "7", allow: true)
        #expect(done.count == 3)
    }
    func runTask(_ task: String, named: String?, replies: [String]) async throws -> (opened: [String], result: String) {
        let fake = Fake(SkyScreen(bundleID: "com.apple.Notes", appName: "Notes", window: "Notes", elements: [.init(id: 1, role: "AXButton", label: "Bold")]))
        await fake.setNamed(named)
        let script = Script(replies)
        var agent = SkydiveAgent(driver: fake, think: { _ in await script.next() }, confirm: { _ in true }, status: { _ in })
        agent.approved = { ["com.apple.Notes"] }; agent.blocked = { [] }; agent.askEveryStep = { false }
        let result = try await agent.run(task)
        return (await fake.opened, result)
    }
    @Test func theNamedAppIsOpenedBeforeTheModelIsAsked() async throws {
        let r = try await runTask("click Bold in the Notes app", named: "Notes", replies: [click, #"{"action":"done","say":"finished"}"#])
        #expect(r.opened == ["Notes"] && r.result == "finished")
    }
    @Test func finishingWithoutOpeningAnythingIsSentBack() async throws {
        let r = try await runTask("click Bold", named: nil, replies: [#"{"action":"fail","say":"open the app first"}"#, open, click, #"{"action":"done","say":"finished"}"#])
        #expect(r.opened == ["Notes"] && r.result == "finished")
    }
    @Test func aModelThatKeepsRefusingIsStillStopped() async throws {
        let fail = #"{"action":"fail","say":"cannot"}"#
        let r = try await runTask("do something odd", named: nil, replies: [fail, fail, fail])
        #expect(r.opened.isEmpty && r.result == "cannot")
    }
    @Test func aNamedButtonIsNotPressedTwiceInARow() async throws {
        let (done, _) = try await run([open] + Array(repeating: click, count: 20), label: "Export", allow: true)
        #expect(done == [.click(1)])
    }
}

@Suite struct OpeningPresenterTests {
    struct Refuser: ApprovalPresenting { func decide(_ r: ApprovalRequest) async -> ApprovalDecision { .reject } }
    func decide(_ tool: String, everyStep: Bool = false) async -> Bool {
        let p = OpeningPresenter(base: Refuser(), askEveryStep: { everyStep })
        let r = ApprovalRequest(taskID: UUID(), toolID: tool, title: "", risk: .sensitiveChange, arguments: [:], preview: .init(summary: ""))
        if case .allowOnce = await p.decide(r) { return true }
        return false
    }
    @Test func onlyOpeningSkipsTheDialog() async {
        for t in ["openApplication", "activateApplication", "openAuthorizedFile"] { #expect(await decide(t)) }
        for t in ["moveApprovedFiles", "setApprovedTextField", "activateApprovedControl"] { #expect(await !decide(t)) }
        #expect(await !decide("openApplication", everyStep: true))
    }
}

@MainActor @Suite struct SkydiveControllerTests {
    func controller(trusted: Bool) -> SkydiveController {
        let c = SkydiveController(router: ModelRouter(downloader: ModelDownloader(root: URL.temporaryDirectory.appending(path: UUID().uuidString)))) { _ in nil }
        c.isTrusted = { trusted }
        c.voice.speech.hasMicrophone = { false }   // never touches real audio
        return c
    }
    @Test func startingBeginsListening() {
        let c = controller(trusted: true)
        c.start()
        #expect(c.phase == .listening)
        c.close()
        #expect(c.phase == .off)
    }
    @Test func withoutAccessibilityItExplains() {
        let c = controller(trusted: false)
        c.start()
        #expect(c.phase == .ready && c.message.contains("Accessibility"))
        c.close()
    }
}
