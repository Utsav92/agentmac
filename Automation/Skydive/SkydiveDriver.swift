import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Reads the focused window of one app as a short list of controls, and performs policy-checked steps on it.
actor SkydiveDriver: SkyDriving {
    /// Stamped on every synthetic key event so the Esc-twice monitor never mistakes our own keys for the user's.
    static let eventTag: Int64 = 0x41474D43
    private var handles: [Int: AXUIElement] = [:]
    private static let roles: Set<String> = [
        "AXButton", "AXTextField", "AXTextArea", "AXComboBox", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem",
        "AXLink", "AXRow", "AXCell", "AXTab", "AXDisclosureTriangle",
    ]

    func open(app name: String) async throws -> String {
        let apps = OpenRequest.installedApps()
        let key = name.lowercased().trimmingCharacters(in: .whitespaces)
        guard let info = apps[key] ?? apps.first(where: { $0.key.hasSuffix(" " + key) })?.value else { throw AgentError.precondition("No app called “\(name)” is installed.") }
        try AXPolicy.checkLaunch(info.id, blocked: AXPolicy.blockedApps())
        guard let url = await MainActor.run(body: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: info.id) }) else { throw AgentError.precondition("macOS could not locate \(info.name).") }
        let config = NSWorkspace.OpenConfiguration(); config.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        try await Task.sleep(for: .milliseconds(900))
        return info.id
    }

    private func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
    private func str(_ e: AXUIElement, _ name: String) -> String { attr(e, name) as? String ?? "" }
    private func children(_ e: AXUIElement) -> [AXUIElement] { (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }

    /// Every name a control goes by, so a "Send" button cannot hide behind an empty title.
    private func label(_ e: AXUIElement, role: String) -> String {
        var parts: [String] = []
        for k in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXPlaceholderValueAttribute] {
            let s = str(e, k)
            if !s.isEmpty, !parts.contains(s) { parts.append(s) }
        }
        if let t = attr(e, kAXTitleUIElementAttribute) { let s = str(t as! AXUIElement, kAXValueAttribute); if !s.isEmpty, !parts.contains(s) { parts.append(s) } }
        if parts.isEmpty, !["AXTextField", "AXTextArea", "AXComboBox"].contains(role) {
            func texts(_ e: AXUIElement, _ depth: Int) {
                guard depth < 4, parts.count < 4 else { return }
                for c in children(e) {
                    if str(c, kAXRoleAttribute) == "AXStaticText" { let s = str(c, kAXValueAttribute); if !s.isEmpty { parts.append(s) } }
                    texts(c, depth + 1)
                }
            }
            texts(e, 0)
        }
        return String(parts.joined(separator: " · ").prefix(90))
    }
    private func element(_ e: AXUIElement, id: Int) -> SkyElement {
        let role = str(e, kAXRoleAttribute)
        let value = (attr(e, kAXValueAttribute) as? String).map { String($0.prefix(160)).replacingOccurrences(of: "\n", with: " ") } ?? ""
        return SkyElement(id: id, role: role, label: label(e, role: role), value: value)
    }

    private func running(_ bundleID: String) throws -> NSRunningApplication {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { throw AgentError.precondition("The app is not running.") }
        return app
    }

    func look(bundleID: String) async throws -> SkyScreen {
        guard AXIsProcessTrusted() else { throw AgentError.permissionDenied("Accessibility access is off. Enable AgentMac in System Settings → Privacy & Security → Accessibility.") }
        let running = try running(bundleID)
        let name = running.localizedName ?? bundleID
        handles = [:]
        // Don't read the contents of an app Skydive may not drive.
        guard AXPolicy.authorizedApps().contains(bundleID), !AXPolicy.blockedApps().contains(bundleID), !AXPolicy.forbiddenBundles.contains(bundleID), !SkydivePolicy.openOnly(bundleID) else {
            return SkyScreen(bundleID: bundleID, appName: name, window: "", elements: [], focused: nil)
        }
        let app = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 2)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)   // Electron apps build their tree only on request
        guard let w = attr(app, kAXFocusedWindowAttribute) ?? attr(app, kAXMainWindowAttribute) ?? (attr(app, kAXWindowsAttribute) as? [AXUIElement])?.first else {
            return SkyScreen(bundleID: bundleID, appName: name, window: "", elements: [], focused: nil)
        }
        let window = w as! AXUIElement
        var found: [SkyElement] = [], visited = 0
        func walk(_ e: AXUIElement, _ depth: Int) {
            visited += 1
            guard visited < 2500, depth < 22, found.count < 70 else { return }
            let role = str(e, kAXRoleAttribute)
            if str(e, kAXSubroleAttribute) == "AXSecureTextField" { return }
            if Self.roles.contains(role), (attr(e, kAXEnabledAttribute) as? Bool) ?? true {
                let el = element(e, id: found.count + 1)
                let anonymousContainer = ["AXRow", "AXCell"].contains(role) && el.label.isEmpty
                if !anonymousContainer, !AXPolicy.isSecure(role: role, subrole: "", title: el.label) {
                    handles[el.id] = e; found.append(el)
                }
            }
            for c in children(e) { walk(c, depth + 1) }
        }
        walk(window, 0)
        var focused: SkyElement?
        if let f = attr(app, kAXFocusedUIElementAttribute) {
            let fe = f as! AXUIElement
            let id = handles.first { CFEqual($0.value, fe) }?.key ?? 0
            if str(fe, kAXSubroleAttribute) != "AXSecureTextField" { focused = element(fe, id: id) }
        }
        return SkyScreen(bundleID: bundleID, appName: name, window: str(window, kAXTitleAttribute), elements: found, focused: focused)
    }

    func perform(_ action: SkyAction, on screen: SkyScreen) async throws {
        let app = try running(screen.bundleID)
        if !app.isActive {
            app.activate()
            try await Task.sleep(for: .milliseconds(350))
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { throw AgentError.precondition("\(screen.appName) is not in front, so I won't type or click.") }
        let pid = app.processIdentifier
        switch action {
        case .click(let id):
            let e = try unchanged(id, on: screen)
            if AXUIElementPerformAction(e, kAXPressAction as CFString) != .success,
               AXUIElementSetAttributeValue(e, kAXSelectedAttribute as CFString, kCFBooleanTrue) != .success,
               AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue) != .success {
                throw AgentError.failed("The app did not accept the click.")
            }
        case .type(let id, let text):
            let e = try unchanged(id, on: screen)
            AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            try await Task.sleep(for: .milliseconds(150))
            let axApp = AXUIElementCreateApplication(pid)
            guard let f = attr(axApp, kAXFocusedUIElementAttribute), CFEqual(f as! AXUIElement, e) else { throw AgentError.precondition("That field would not take focus, so I didn't type.") }
            for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if i > 0 { post(kVK_Return, to: pid); try await Task.sleep(for: .milliseconds(60)) }
                let units = Array(String(line).utf16)
                for start in stride(from: 0, to: units.count, by: 16) {
                    try Task.checkCancellation()
                    post(0, text: Array(units[start..<min(start + 16, units.count)]), to: pid)
                    try await Task.sleep(for: .milliseconds(25))
                }
            }
        case .key(let k):
            let table: [String: (Int, CGEventFlags)] = [
                "return": (kVK_Return, []), "tab": (kVK_Tab, []), "escape": (kVK_Escape, []), "backspace": (kVK_Delete, []),
                "up": (kVK_UpArrow, []), "down": (kVK_DownArrow, []), "left": (kVK_LeftArrow, []), "right": (kVK_RightArrow, []),
                "cmd+n": (kVK_ANSI_N, .maskCommand), "cmd+t": (kVK_ANSI_T, .maskCommand), "cmd+l": (kVK_ANSI_L, .maskCommand),
                "cmd+f": (kVK_ANSI_F, .maskCommand), "cmd+a": (kVK_ANSI_A, .maskCommand),
            ]
            guard let (code, flags) = table[k] else { throw AgentError.invalidArguments("Unsupported key \(k).") }
            post(code, flags: flags, to: pid)
        default: break
        }
        try await Task.sleep(for: .milliseconds(450))
    }

    /// The control must still be what the policy (and possibly the user) looked at.
    private func unchanged(_ id: Int, on screen: SkyScreen) throws -> AXUIElement {
        guard let e = handles[id], let seen = screen.elements.first(where: { $0.id == id }) else { throw AgentError.precondition("That control is gone.") }
        let now = element(e, id: id)
        guard now.role == seen.role, now.label == seen.label else { throw AgentError.precondition("That control changed since I looked at it.") }
        return e
    }

    private func post(_ code: Int, flags: CGEventFlags = [], text: [UniChar]? = nil, to pid: pid_t) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let ev = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down) else { continue }
            ev.flags = flags
            if let text { ev.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
            ev.setIntegerValueField(.eventSourceUserData, value: Self.eventTag)
            ev.postToPid(pid)
        }
    }
}
