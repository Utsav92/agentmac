import Foundation

struct SkyElement: Sendable, Equatable {
    var id: Int
    var role: String
    var label: String
    var value: String = ""
    var isText: Bool { ["AXTextField", "AXTextArea", "AXComboBox"].contains(role) }
}

struct SkyScreen: Sendable {
    var bundleID: String
    var appName: String
    var window: String
    var elements: [SkyElement]
    var focused: SkyElement?
    var described: String {
        var lines = ["App: \(appName)   Window: \(window.isEmpty ? "(no window)" : window)"]
        if let f = focused { lines.append("Focused: \(f.role.dropFirst(2)) \"\(f.label)\"") }
        lines += elements.map { e in "[\(e.id)] \(e.role.dropFirst(2)) \"\(e.label)\"" + (e.value.isEmpty ? "" : " = \"\(e.value)\"") }
        return lines.joined(separator: "\n")
    }
}

/// Everything the model is able to ask for. There is no action for running code, shortcuts outside a short list, or raw mouse input.
enum SkyAction: Equatable, Sendable {
    case open(String)
    case click(Int)
    case type(Int, String)
    case key(String)
    case done(String)
    case fail(String)

    static let keys: Set<String> = ["return", "tab", "escape", "up", "down", "left", "right", "backspace", "cmd+n", "cmd+t", "cmd+l", "cmd+f", "cmd+a"]

    static func parse(_ raw: String) -> SkyAction? {
        guard let start = raw.firstIndex(of: "{") else { return nil }
        // First complete JSON object in the reply; small models like to add prose or a second object.
        var end = raw.index(after: start)
        var obj: [String: Any]?
        while let close = raw[end...].firstIndex(of: "}") {
            if let o = try? JSONSerialization.jsonObject(with: Data(raw[start...close].utf8)) as? [String: Any] { obj = o; break }
            end = raw.index(after: close)
        }
        guard let o = obj, let a = (o["action"] as? String)?.lowercased() else { return nil }
        let id = (o["id"] as? Int) ?? (o["id"] as? String).flatMap(Int.init)
        let text = o["text"] as? String
        switch a {
        case "open": return (o["app"] as? String).map { .open($0) }
        case "click": return id.map { .click($0) }
        case "type": if let id, let text { return .type(id, text) } else { return nil }
        case "key": return (o["key"] as? String).map { .key($0.lowercased().replacingOccurrences(of: " ", with: "")) }
        case "done": return .done((o["say"] as? String) ?? "Done.")
        case "fail": return .fail((o["say"] as? String) ?? "I couldn't do that.")
        default: return nil
        }
    }
}

enum SkyVerdict: Equatable, Sendable {
    case allow
    case ask(String)
    case refuse(String)
}

/// Decides, in code, whether a proposed action runs, waits for the user, or is refused. The model has no say.
enum SkydivePolicy {
    /// Apps where typing or clicking can execute code or administer the Mac. They can be opened, never driven.
    static let openOnly: Set<String> = [
        "com.apple.ScriptEditor2", "com.apple.Automator", "com.apple.shortcuts", "com.apple.dt.Xcode", "com.apple.dt.Xcode.beta",
        "com.google.antigravity", "com.microsoft.VSCode", "com.apple.Console", "com.apple.ActivityMonitor", "com.apple.DiskUtility",
        "com.apple.MigrateAssistant", "com.anthropic.claudefordesktop", "derivative.TouchDesigner", "com.apple.SwiftPlaygrounds",
    ]
    static let messaging: Set<String> = [
        "com.apple.MobileSMS", "com.apple.mail", "net.whatsapp.WhatsApp", "com.apple.FaceTime", "com.apple.mobilephone",
    ]
    static let browsers: Set<String> = ["com.apple.Safari", "com.google.Chrome"]
    static let risky = #"(?i)\b(send|sent|post|reply|forward|share|publish|submit|tweet|call|facetime|audio|video|dial|delete|remove|trash|erase|empty|discard|clear|unsend|block|report|buy|pay|purchase|order|checkout|check out|subscribe|donate|book|reserve|transfer|redeem|get|install|uninstall|update|download|confirm|accept|agree|allow|authorize|sign|log out|logout|leave|replace|overwrite|save|ok|yes|continue|done)\b"#

    static func openOnly(_ bundleID: String) -> Bool {
        openOnly.contains(bundleID) || bundleID.hasPrefix("com.jetbrains.") || bundleID.hasPrefix("derivative.")
    }

    static func evaluate(_ action: SkyAction, on screen: SkyScreen?, approved: Set<String>, blocked: Set<String>, ownBundleID: String) -> SkyVerdict {
        switch action {
        case .done, .fail, .open: return .allow
        default: break
        }
        guard let screen else { return .refuse("No app is open yet. Open one first.") }
        let app = screen.bundleID
        if app == ownBundleID { return .refuse("I don't operate my own window.") }
        if AXPolicy.forbiddenBundles.contains(app) { return .refuse("\(screen.appName) controls security settings or runs commands. Do this one yourself.") }
        if blocked.contains(app) { return .refuse("\(screen.appName) is on your blocked list.") }
        if !approved.contains(app) { return .refuse("\(screen.appName) isn't in your allowed apps. Add it in Settings → Automation.") }
        if openOnly(app) { return .refuse("I can open \(screen.appName), but I don't click or type in it, because that can run code on your Mac.") }
        let name = screen.appName
        func matchesRisk(_ s: String) -> Bool { s.range(of: risky, options: .regularExpression) != nil }

        switch action {
        case .click(let id):
            guard let e = screen.elements.first(where: { $0.id == id }) else { return .refuse("There is no element \(id).") }
            if AXPolicy.isSecure(role: e.role, subrole: "", title: e.label) { return .refuse("That is a password or payment field.") }
            if e.isText { return .allow }
            if e.label.isEmpty { return .ask("Click an unlabelled control in \(name)? I can't tell what it does.") }
            if matchesRisk(e.label) { return .ask("Click “\(e.label)” in \(name)?") }
            return .allow
        case .type(let id, let text):
            guard let e = screen.elements.first(where: { $0.id == id }) else { return .refuse("There is no element \(id).") }
            guard e.isText else { return .refuse("Element \(id) is not a text field.") }
            if AXPolicy.isSecure(role: e.role, subrole: "", title: e.label) { return .refuse("That is a password or payment field.") }
            if text.range(of: #"(?:\d[ -]?){13,19}"#, options: .regularExpression) != nil { return .refuse("That looks like a card number. Type it yourself.") }
            if text.contains(where: \.isNewline), messaging.contains(app) || browsers.contains(app) { return .ask("Type this in \(name)? The line break may send it:\n\(text)") }
            return .allow
        case .key(let k):
            guard SkyAction.keys.contains(k) else { return .refuse("The key \(k) isn't one I'm allowed to press.") }
            let f = screen.focused
            switch k {
            case "return":
                guard let f, f.isText else { return .ask("Press Return in \(name)? It may confirm something.") }
                if messaging.contains(app) { return .ask("Press Return in \(name)? This may send your message.") }
                if browsers.contains(app), f.label.range(of: #"(?i)address|search|url|location"#, options: .regularExpression) == nil { return .ask("Press Return in \(name)? This may submit a form.") }
                return .allow
            case "backspace":
                return f?.isText == true ? .allow : .ask("Press Delete in \(name)? This may delete the selected item.")
            default: return .allow
            }
        default: return .allow
        }
    }
}
