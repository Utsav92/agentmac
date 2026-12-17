import AppKit
import Observation
import SwiftUI

/// Owns the floating Skydive bar: listen, run the task, listen again.
@MainActor @Observable
final class SkydiveController {
    enum Phase: Equatable { case off, listening, ready, working, asking(String) }
    private(set) var phase: Phase = .off
    private(set) var message = ""
    var draft = ""
    let voice = VoiceController()

    @ObservationIgnored private let router: ModelRouter
    @ObservationIgnored private var panel: FloatingPanel?
    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private var answer: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var lastEscape = Date.distantPast
    @ObservationIgnored private var silentRounds = 0
    @ObservationIgnored var isTrusted: () -> Bool = { AXIsProcessTrusted() }

    init(router: ModelRouter, modelDirectory: @escaping (String) -> URL?) {
        self.router = router
        voice.modelDirectory = modelDirectory
    }

    func toggle() { if phase == .off { start() } else { close() } }

    func start() {
        guard phase == .off else { return }
        show()
        message = ""; draft = ""; silentRounds = 0
        phase = .ready   // listen() and submit() both ignore calls while off
        guard isTrusted() else {
            message = "Turn on AgentMac in System Settings → Privacy & Security → Accessibility, then start Skydive again."
            return
        }
        listen()
    }

    func close() {
        stopTask()
        voice.cancel()
        phase = .off
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        panel?.orderOut(nil)
    }

    func listen() {
        guard phase != .off, run == nil else { return }
        phase = .listening; draft = ""
        voice.start(deliver: { [weak self] in self?.draft = $0 },
                    completion: { [weak self] in guard let self else { return }; self.submit(self.draft) },
                    idle: { [weak self] in self?.heardNothing() })
    }
    func pauseListening() {
        voice.cancel()
        if phase == .listening { phase = .ready }
    }
    private func heardNothing() {
        guard phase == .listening else { return }
        silentRounds += 1
        // Don't hold the microphone open forever in an empty room.
        if silentRounds >= 3 { phase = .ready; message = "Mic off after a few quiet minutes. Press the mic to talk again." }
        else { Task { @MainActor in self.listen() } }
    }

    func submit(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, run == nil, phase != .off else { return }
        voice.cancel()
        silentRounds = 0; draft = ""
        let word = text.lowercased().trimmingCharacters(in: .punctuationCharacters)
        if ["stop", "stop listening", "close", "exit skydive"].contains(word) { close(); return }
        phase = .working; message = "Starting…"
        let router = router
        let agent = SkydiveAgent(
            driver: SkydiveDriver(),
            think: { turns in try await Self.think(router, turns) },
            confirm: { [weak self] q in await self?.ask(q) ?? false },
            status: { [weak self] s in await self?.setStatus(s) })
        run = Task {
            var result: String
            do { result = try await agent.run(text) }
            catch is CancellationError { result = "Stopped." }
            catch { result = error.localizedDescription }
            guard !Task.isCancelled else { return }
            run = nil
            message = result
            listen()
        }
    }

    /// Qwen3 4B is the smallest catalog model that drives the loop reliably; fall back to the chosen model without it.
    nonisolated static func think(_ router: ModelRouter, _ turns: [ChatTurn]) async throws -> String {
        let model: any LanguageModelProvider
        if let q = try? await router.provider(id: "qwen3-4b") { model = q } else { model = try await router.language() }
        var out = ""
        for try await piece in model.stream(turns, options: .init(temperature: 0.1, topP: 0.9, maxTokens: 220)) {
            try Task.checkCancellation()
            out += piece
        }
        return out
    }

    private func setStatus(_ s: String) { if phase == .working { message = s } }

    private func ask(_ question: String) async -> Bool {
        guard phase == .working, !Task.isCancelled else { return false }
        return await withCheckedContinuation { c in
            answer = c
            phase = .asking(question)
            NSSound(named: "Funk")?.play()
        }
    }
    func respond(_ allow: Bool) {
        let c = answer; answer = nil
        if case .asking = phase { phase = .working }
        c?.resume(returning: allow)
    }

    /// Esc twice, or the stop button.
    func stopTask() {
        run?.cancel(); run = nil
        respond(false)
        if phase != .off { phase = .ready; message = "Stopped." }
        voice.cancel()
    }

    private func escapePressed() {
        let now = Date.now
        if now.timeIntervalSince(lastEscape) < 0.8 { lastEscape = .distantPast; stopTask() } else { lastEscape = now }
    }

    private func show() {
        if panel == nil {
            let p = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 150), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.level = .floating; p.isOpaque = false; p.backgroundColor = .clear; p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false; p.isMovableByWindowBackground = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = NSHostingView(rootView: SkydiveBar(sky: self))
            panel = p
        }
        if let f = NSScreen.main?.visibleFrame, let p = panel { p.setFrameOrigin(NSPoint(x: f.midX - p.frame.width / 2, y: f.minY + 24)) }
        panel?.orderFrontRegardless()
        let isEscape: (NSEvent) -> Bool = { $0.keyCode == 53 && !$0.isARepeat && $0.cgEvent?.getIntegerValueField(.eventSourceUserData) != SkydiveDriver.eventTag }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard isEscape(e) else { return }
            MainActor.assumeIsolated { self?.escapePressed() }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if isEscape(e) { MainActor.assumeIsolated { self?.escapePressed() } }
            return e
        }) { monitors.append(l) }
    }
}
