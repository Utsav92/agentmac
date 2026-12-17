import AppKit
import ApplicationServices

struct AXNode: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var role: String
    var title: String
    var value: String?
    var enabled: Bool
    var frame: CGRect?
    var availableActions: [String]
    var depth: Int
}

struct AXSnapshot: Sendable {
    var bundleID: String
    var appName: String
    var windowTitle: String
    var nodes: [AXNode]
    var truncated: Bool
    var fingerprint: String {
        Hashing.sha256(Data(([bundleID, windowTitle] + nodes.map { "\($0.role)|\($0.title)|\($0.value ?? "")|\($0.enabled)" }).joined(separator: "\n").utf8))
    }
    var compact: String {
        "App: \(appName) — Window: \(windowTitle)\n" + nodes.map { n in
            String(repeating: " ", count: n.depth) + "[\(n.id)] \(n.role.replacingOccurrences(of: "AX", with: "")) \(n.title)" + (n.value.map { " = \($0)" } ?? "") + (n.enabled ? "" : " (disabled)")
        }.joined(separator: "\n") + (truncated ? "\n… (truncated)" : "")
    }
}

protocol AccessibilityControlling: Sendable {
    func snapshot(bundleID: String) async throws -> AXSnapshot
    func press(bundleID: String, role: String, title: String) async throws -> (before: String, after: String)
    func setText(bundleID: String, role: String, title: String, text: String) async throws -> String
}

enum AXPolicy {
    /// Apps that own authentication, consent or security UI. Never read or driven.
    static let forbiddenBundles: Set<String> = [
        "com.apple.SecurityAgent", "com.apple.loginwindow", "com.apple.systempreferences", "com.apple.keychainaccess", "com.apple.Passwords",
        "com.apple.LocalAuthentication.UIAgent", "com.apple.UserNotificationCenter", "com.apple.coreservices.uiagent", "com.apple.Terminal", "com.googlecode.iterm2",
    ]
    static func isSecure(role: String, subrole: String, title: String) -> Bool {
        role == "AXSecureTextField" || subrole == "AXSecureTextField" || title.range(of: #"(?i)password|passcode|\bpin\b|cvv|card number|one-time code"#, options: .regularExpression) != nil
    }
    static func authorizedApps() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "automation.approvedApps") ?? [])
    }
    static func blockedApps() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "automation.blockedApps") ?? [])
    }
    /// Launching or focusing an app is gated by the per-action approval dialog, not by the automation allowlist.
    static func checkLaunch(_ bundleID: String, blocked: Set<String>) throws {
        try check(bundleID, approved: [bundleID], blocked: blocked)
    }
    static func check(_ bundleID: String, approved: Set<String>, blocked: Set<String>) throws {
        if forbiddenBundles.contains(bundleID) { throw AgentError.manualHandoff("\(bundleID) handles security or system consent. Please do this step yourself.") }
        if blocked.contains(bundleID) { throw AgentError.permissionDenied("\(bundleID) is on your blocked list.") }
        guard approved.contains(bundleID) else { throw AgentError.permissionDenied("\(bundleID) is not an authorized application. Add it in Settings → Automation.") }
    }
}

/// Reads and drives other apps through the public AX API. Elements are re-resolved for every action.
actor AccessibilityEngine: AccessibilityControlling {
    var maxDepth = 12
    var maxNodes = 400

    private func root(_ bundleID: String) throws -> (AXUIElement, String) {
        try AXPolicy.check(bundleID, approved: AXPolicy.authorizedApps(), blocked: AXPolicy.blockedApps())
        guard AXIsProcessTrusted() else { throw AgentError.permissionDenied("Accessibility access is off. Enable AgentMac in System Settings → Privacy & Security → Accessibility.") }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { throw AgentError.precondition("\(bundleID) is not running.") }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(el, 2)
        return (el, app.localizedName ?? bundleID)
    }
    private func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
    private func str(_ e: AXUIElement, _ name: String) -> String { attr(e, name) as? String ?? "" }
    private func label(_ e: AXUIElement) -> String {
        for k in [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute] { let s = str(e, k); if !s.isEmpty { return s } }
        return ""
    }
    private func window(_ app: AXUIElement) throws -> AXUIElement {
        if let w = attr(app, kAXFocusedWindowAttribute) ?? attr(app, kAXMainWindowAttribute) { return w as! AXUIElement }
        if let ws = attr(app, kAXWindowsAttribute) as? [AXUIElement], let w = ws.first { return w }
        throw AgentError.precondition("The application has no open window.")
    }

    private func walk(_ e: AXUIElement, depth: Int, visit: (AXUIElement, Int, String, String) -> Bool) {
        let role = str(e, kAXRoleAttribute), name = label(e)
        if AXPolicy.isSecure(role: role, subrole: str(e, kAXSubroleAttribute), title: name) { return }
        guard visit(e, depth, role, name), depth < maxDepth else { return }
        for child in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(child, depth: depth + 1, visit: visit) }
    }

    func snapshot(bundleID: String) async throws -> AXSnapshot {
        let (app, name) = try root(bundleID)
        let win = try window(app)
        var nodes: [AXNode] = [], truncated = false, seen = Set<String>(), count = 0
        walk(win, depth: 0) { e, depth, role, title in
            count += 1
            if nodes.count >= maxNodes || count > maxNodes * 8 { truncated = true; return false }
            if (attr(e, "AXHidden") as? Bool) == true { return false }
            var frame = CGRect.zero
            if let p = attr(e, kAXPositionAttribute) { AXValueGetValue(p as! AXValue, .cgPoint, &frame.origin) }
            if let s = attr(e, kAXSizeAttribute) { AXValueGetValue(s as! AXValue, .cgSize, &frame.size) }
            let raw = attr(e, kAXValueAttribute)
            let value = (raw as? String).map { String($0.prefix(200)) } ?? (raw as? NSNumber)?.stringValue
            var acts: CFArray?
            AXUIElementCopyActionNames(e, &acts)
            let actions = (acts as? [String]) ?? []
            let interesting = !title.isEmpty || !(value ?? "").isEmpty || actions.contains("AXPress")
            if interesting, seen.insert("\(role)|\(title)|\(value ?? "")|\(frame)").inserted {
                nodes.append(AXNode(id: "element-\(nodes.count + 1)", role: role, title: title, value: value, enabled: (attr(e, kAXEnabledAttribute) as? Bool) ?? true, frame: frame, availableActions: actions, depth: depth))
            }
            return true
        }
        return AXSnapshot(bundleID: bundleID, appName: name, windowTitle: str(win, kAXTitleAttribute), nodes: nodes, truncated: truncated)
    }

    private func resolve(_ bundleID: String, role: String, title: String) throws -> AXUIElement {
        let (app, _) = try root(bundleID)
        var matches: [AXUIElement] = []
        walk(try window(app), depth: 0) { e, _, r, t in
            if r == role, t == title { matches.append(e) }
            return matches.count < 2
        }
        guard let e = matches.first else { throw AgentError.precondition("No \(role) named “\(title)” in the current window. The interface may have changed.") }
        guard matches.count == 1 else { throw AgentError.precondition("More than one \(role) is named “\(title)”; refusing to guess.") }
        guard (attr(e, kAXEnabledAttribute) as? Bool) ?? true else { throw AgentError.precondition("“\(title)” is disabled.") }
        return e
    }

    func press(bundleID: String, role: String, title: String) async throws -> (before: String, after: String) {
        let before = try await snapshot(bundleID: bundleID).fingerprint
        let e = try resolve(bundleID, role: role, title: title)
        let rc = AXUIElementPerformAction(e, kAXPressAction as CFString)
        guard rc == .success else { throw AgentError.failed("The application refused the press action (AXError \(rc.rawValue)).") }
        try await Task.sleep(for: .milliseconds(450))
        let after = (try? await snapshot(bundleID: bundleID).fingerprint) ?? "window-closed"
        return (before, after)
    }

    func setText(bundleID: String, role: String, title: String, text: String) async throws -> String {
        guard ["AXTextField", "AXTextArea", "AXComboBox"].contains(role) else { throw AgentError.invalidArguments("\(role) is not a text field.") }
        let e = try resolve(bundleID, role: role, title: title)
        let rc = AXUIElementSetAttributeValue(e, kAXValueAttribute as CFString, text as CFString)
        guard rc == .success else { throw AgentError.failed("The application refused the text (AXError \(rc.rawValue)).") }
        try await Task.sleep(for: .milliseconds(250))
        return str(e, kAXValueAttribute)
    }
}

/// Publishes a callback when the focused app's UI changes. Used to refresh the inspector.
@MainActor
final class AXChangeObserver {
    private var observer: AXObserver?
    var onChange: (() -> Void)?
    func watch(pid: pid_t) {
        stop()
        guard AXIsProcessTrusted() else { return }
        var obs: AXObserver?
        let cb: AXObserverCallback = { _, _, _, ctx in
            guard let ctx else { return }
            let me = Unmanaged<AXChangeObserver>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { me.onChange?() }
        }
        guard AXObserverCreate(pid, cb, &obs) == .success, let obs else { return }
        let app = AXUIElementCreateApplication(pid)
        for n in [kAXFocusedWindowChangedNotification, kAXFocusedUIElementChangedNotification, kAXTitleChangedNotification] {
            AXObserverAddNotification(obs, app, n as CFString, Unmanaged.passUnretained(self).toOpaque())
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observer = obs
    }
    func stop() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode) }
        observer = nil
    }
}
