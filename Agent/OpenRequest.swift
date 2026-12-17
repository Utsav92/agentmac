import Foundation

/// Understands "open Finder", "open the finder and open an image", "launch Notes then open this PDF".
struct OpenRequest: Equatable, Sendable {
    enum FileKind: String, Sendable { case image, pdf, folder, any }
    var apps: [AppInfo] = []
    var file: FileKind?

    static func parse(_ text: String, apps installed: [String: AppInfo]) throws -> OpenRequest {
        var out = OpenRequest()
        let body = text.lowercased().replacingOccurrences(of: #"^\s*((hey|please|can you|could you)[, ]+)*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*(,|\band then\b|\bthen\b|\band\b)\s*"#, with: "\n", options: .regularExpression)
        for raw in body.split(separator: "\n") {
            var c = String(raw).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            func strip(_ pattern: String) { c = c.replacingOccurrences(of: pattern, with: "", options: .regularExpression) }
            strip(#"^((please|also|open|launch|start|up|show me|show)\b\s*)+"#)
            let indefinite = c.range(of: #"^(a|an|any|some|this|that)\b"#, options: .regularExpression) != nil
            strip(#"^((the|a|an|my|any|some|this|that)\b\s*)+"#)
            strip(#"(\s+(for me|please))+$"#)
            if c.isEmpty { continue }
            let name = c.replacingOccurrences(of: #"\s+(app|application)$"#, with: "", options: .regularExpression)
            // An app's exact name wins ("open Photos"), unless it was asked for as a thing ("open a photo").
            if !indefinite, let app = installed[name] { if !out.apps.contains(app) { out.apps.append(app) } }
            else if c.range(of: #"\b(images?|photos?|pictures?|pics?|screenshots?)\b"#, options: .regularExpression) != nil { out.file = .image }
            else if c.range(of: #"\bpdfs?\b"#, options: .regularExpression) != nil { out.file = .pdf }
            else if c.range(of: #"\bfolders?\b"#, options: .regularExpression) != nil { out.file = .folder }
            else if c.range(of: #"\b(files?|documents?|it)\b"#, options: .regularExpression) != nil { out.file = out.file ?? .any }
            else { throw AgentError.precondition("I couldn't find an app called “\(name)” on this Mac. Try its exact name, like “open Safari”, or say “open an image” to pick a file.") }
        }
        return out
    }

    /// Applications in the standard locations, keyed by lowercased name.
    static func installedApps() -> [String: AppInfo] {
        var found: [String: AppInfo] = [:]
        let roots = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices", NSHomeDirectory() + "/Applications"]
        for root in roots {
            let urls = (try? FileManager.default.contentsOfDirectory(at: URL(filePath: root), includingPropertiesForKeys: nil)) ?? []
            for u in urls where u.pathExtension == "app" {
                guard let id = Bundle(url: u)?.bundleIdentifier else { continue }
                let name = u.deletingPathExtension().lastPathComponent
                if found[name.lowercased()] == nil { found[name.lowercased()] = AppInfo(id: id, name: name) }
            }
        }
        // Safari lives in a cryptex and does not always appear in a directory listing.
        if found["safari"] == nil { found["safari"] = AppInfo(id: "com.apple.Safari", name: "Safari") }
        return found
    }
}
