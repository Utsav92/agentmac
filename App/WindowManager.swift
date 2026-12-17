import AppKit
import Carbon.HIToolbox
import SwiftUI

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

enum HotKeyPreset: String, CaseIterable, Identifiable {
    case optionSpace = "⌥ Space", controlSpace = "⌃ Space", optionShiftSpace = "⌥⇧ Space", commandShiftA = "⌘⇧ A", controlOptionV = "⌃⌥ V", controlOptionSpace = "⌃⌥ Space", controlOptionS = "⌃⌥ S"
    var id: String { rawValue }
    var combo: (key: Int, mods: Int) {
        switch self {
        case .optionSpace: (kVK_Space, optionKey)
        case .controlSpace: (kVK_Space, controlKey)
        case .optionShiftSpace: (kVK_Space, optionKey | shiftKey)
        case .commandShiftA: (kVK_ANSI_A, cmdKey | shiftKey)
        case .controlOptionV: (kVK_ANSI_V, controlKey | optionKey)
        case .controlOptionSpace: (kVK_Space, controlKey | optionKey)
        case .controlOptionS: (kVK_ANSI_S, controlKey | optionKey)
        }
    }
}

/// Global shortcuts through Carbon's RegisterEventHotKey, which needs no Accessibility or Input Monitoring permission.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var actions: [UInt32: () -> Void] = [:]
    private var installed = false

    /// Returns false when macOS refuses the combination, typically because another app owns it.
    @discardableResult
    func register(id: UInt32, _ preset: HotKeyPreset, action: @escaping () -> Void) -> Bool {
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
                let id = hk.id
                MainActor.assumeIsolated { HotKeyCenter.shared.actions[id]?() }
                return noErr
            }, 1, &spec, nil, nil)
            installed = true
        }
        if let old = refs.removeValue(forKey: id) { UnregisterEventHotKey(old) }
        var ref: EventHotKeyRef?
        let c = preset.combo
        let rc = RegisterEventHotKey(UInt32(c.key), UInt32(c.mods), EventHotKeyID(signature: 0x41474D43, id: id), GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        guard rc == noErr, let ref else { return false }
        refs[id] = ref; actions[id] = action
        return true
    }
}

@MainActor
final class WindowManager {
    static let shared = WindowManager()
    private var palette: FloatingPanel?
    private var overlay: NSPanel?
    private weak var app: AppModel?
    var openMainWindow: (() -> Void)?
    private(set) var previousApp: NSRunningApplication?
    var hotKeyProblem: String?

    func attach(_ app: AppModel) {
        self.app = app
        registerHotKeys()
        palette = makePalette(app)   // built once up front so showing it later is just an orderFront
    }

    func registerHotKeys() {
        let d = UserDefaults.standard
        let preferred = HotKeyPreset(rawValue: d.string(forKey: SettingKey.hotKey) ?? "") ?? .optionSpace
        let order = [preferred] + [HotKeyPreset.optionSpace, .controlOptionSpace, .optionShiftSpace, .commandShiftA].filter { $0 != preferred }
        hotKeyProblem = nil
        if let got = order.first(where: { p in HotKeyCenter.shared.register(id: 1, p) { [weak self] in self?.togglePalette() } }) {
            if got != preferred { hotKeyProblem = "\(preferred.rawValue) is taken by another app. Using \(got.rawValue)." }
        } else { hotKeyProblem = "No global shortcut could be registered. Use the menu bar icon." }
        let voice = HotKeyPreset(rawValue: d.string(forKey: SettingKey.voiceHotKey) ?? "") ?? .controlOptionV
        HotKeyCenter.shared.register(id: 3, .controlOptionS) { [weak self] in
            guard let app = self?.app else { return }
            if app.skydive.phase == .off { app.startSkydive() } else { app.skydive.close() }
        }
        HotKeyCenter.shared.register(id: 2, voice) { [weak self] in self?.showMain(); self?.app?.startVoice() }
    }

    private func makePalette(_ app: AppModel) -> FloatingPanel {
        let p = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: 440), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel, .closable], backing: .buffered, defer: false)
        p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true
        for b: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] { p.standardWindowButton(b)?.isHidden = true }
        p.level = .floating; p.isMovableByWindowBackground = true; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.identifier = NSUserInterfaceItemIdentifier("command-palette")
        let host = NSHostingView(rootView: CommandPaletteView(app: app).modelContainer(app.deps.container))
        host.sizingOptions = []
        p.contentView = host
        return p
    }

    func togglePalette() {
        guard let p = palette else { return }
        if p.isVisible { hidePalette(); return }
        let start = ContinuousClock.now
        previousApp = NSWorkspace.shared.frontmostApplication
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            let f = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: f.midX - p.frame.width / 2, y: f.midY - p.frame.height / 2))
        }
        p.makeKeyAndOrderFront(nil)
        p.displayIfNeeded()
        let ms = (ContinuousClock.now - start) / .milliseconds(1)
        Log.system.info("palette shown in \(ms, privacy: .public) ms")
    }
    func hidePalette() { palette?.orderOut(nil) }
    func expandPalette() {
        hidePalette(); app?.section = .chat; showMain()
    }

    func showMain() {
        NSApp.activate()
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible }) { w.makeKeyAndOrderFront(nil) }
        else { openMainWindow?() }
    }

    func showOverlay(_ app: AppModel) {
        if overlay == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 150), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.level = .floating; p.isOpaque = false; p.backgroundColor = .clear; p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = NSHostingView(rootView: ExecutionOverlayView(app: app))
            overlay = p
        }
        if let f = NSScreen.main?.visibleFrame { overlay?.setFrameOrigin(NSPoint(x: f.maxX - 356, y: f.minY + 16)) }
        overlay?.orderFrontRegardless()
    }
    func hideOverlay() { overlay?.orderOut(nil) }
}

struct ExecutionOverlayView: View {
    let app: AppModel
    var body: some View {
        if let t = app.task {
            GlassPanel(radius: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "sparkles").foregroundStyle(Theme.ai)
                        Text(t.goal).font(.callout.weight(.semibold)).lineLimit(1)
                        Spacer()
                        Text(t.startedAt, style: .timer).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    let done = t.steps.filter { ["verified", "unverifiable"].contains($0.status) }.count
                    ProgressView(value: Double(done), total: Double(max(1, t.steps.count))).tint(Theme.accent)
                    if let s = t.steps.first(where: { $0.status == "running" }) {
                        Text((try? ToolRegistry.standard.tool(s.tool).spec.name) ?? s.tool).font(.caption)
                    }
                    Text("AgentMac · \(t.paused ? "Paused" : t.state.label)").font(.caption2).foregroundStyle(.secondary)
                    HStack {
                        Button(t.paused ? "Resume" : "Pause") { app.togglePause() }
                        Button("Stop", role: .destructive) { app.stopEverything() }
                        Spacer()
                        Button("View Details") { app.section = .chat; WindowManager.shared.showMain() }
                    }.controlSize(.small)
                }
            }
            .frame(width: 340)
        }
    }
}
