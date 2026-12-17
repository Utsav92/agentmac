import Foundation

/// The set of paths the current request may touch. All checks run on symlink-resolved paths.
struct ResourceScope: Sendable, Equatable {
    var readRoots: [String] = []
    var writeRoots: [String] = []

    static func canonical(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
        // Resolve the deepest existing ancestor with realpath, then re-append the rest.
        var existing = URL(filePath: path).standardizedFileURL.path(percentEncoded: false)
        var tail: [String] = []
        while true {
            if existing.count > 1, existing.hasSuffix("/") { existing.removeLast() }
            if let c = realpath(existing, nil) {
                defer { free(c) }
                var out = String(cString: c)
                for comp in tail.reversed() { out += (out.hasSuffix("/") ? "" : "/") + comp }
                return out
            }
            // A dangling symlink exists for lstat but not realpath: refuse it.
            var st = stat()
            if lstat(existing, &st) == 0 { return nil }
            let u = URL(filePath: existing)
            tail.append(u.lastPathComponent)
            existing = u.deletingLastPathComponent().path(percentEncoded: false)
        }
    }

    static func isInside(_ path: String, _ root: String) -> Bool {
        path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    static let protectedRoots = ["/System", "/Library", "/usr", "/bin", "/sbin", "/private/etc", "/Applications",
                                 NSHomeDirectory() + "/Library", NSHomeDirectory() + "/.ssh"]

    static func isProtectedForWriting(_ path: String) -> Bool {
        if protectedRoots.contains(where: { isInside(path, $0) }) { return true }
        let bundleExts: Set<String> = ["app", "framework", "bundle", "plugin", "kext", "photoslibrary"]
        return URL(filePath: path).pathComponents.contains { bundleExts.contains(($0 as NSString).pathExtension.lowercased()) }
    }

    func checkRead(_ path: String) throws -> URL {
        guard let c = Self.canonical(path),
              (readRoots + writeRoots).contains(where: { r in Self.canonical(r).map { Self.isInside(c, $0) } ?? false })
        else { throw AgentError.outOfScope(path) }
        return URL(filePath: c)
    }

    func checkWrite(_ path: String) throws -> URL {
        guard let c = Self.canonical(path),
              writeRoots.contains(where: { r in Self.canonical(r).map { Self.isInside(c, $0) } ?? false })
        else { throw AgentError.outOfScope(path) }
        // App-owned temp and data dirs live under ~/Library; an explicit root inside a protected area is still refused.
        if Self.isProtectedForWriting(c) { throw AgentError.permissionDenied("\(path) is a system location or application bundle.") }
        return URL(filePath: c)
    }
}
