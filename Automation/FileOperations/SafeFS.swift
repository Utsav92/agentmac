import Foundation

enum SafeFS {
    static func exists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path(percentEncoded: false), &st) == 0
    }
    /// Identity of a file at a point in time: inode + size + mtime. Survives a same-volume rename.
    static func fingerprint(_ url: URL) -> String? {
        var st = stat()
        guard lstat(url.path(percentEncoded: false), &st) == 0 else { return nil }
        if st.st_mode & S_IFMT == S_IFDIR { return "dir:\(st.st_ino)" }
        return "\(st.st_ino):\(st.st_size):\(st.st_mtimespec.tv_sec)"
    }
    /// Atomic rename that fails instead of replacing an existing destination.
    static func moveExclusive(_ from: URL, _ to: URL) throws {
        let a = from.path(percentEncoded: false), b = to.path(percentEncoded: false)
        if renamex_np(a, b, UInt32(RENAME_EXCL)) == 0 { return }
        switch errno {
        case EEXIST: throw AgentError.conflict("\(to.lastPathComponent) already exists. Nothing was overwritten.")
        case EXDEV:
            try FileManager.default.copyItem(at: from, to: to)
            guard try Hashing.sha256(file: from) == Hashing.sha256(file: to) else {
                try? FileManager.default.removeItem(at: to)
                throw AgentError.verificationFailed("cross-volume copy of \(from.lastPathComponent) did not match.")
            }
            try FileManager.default.removeItem(at: from)
        default: throw AgentError.failed("Could not move \(from.lastPathComponent): \(String(cString: strerror(errno)))")
        }
    }
    static func createExclusive(_ data: Data, at url: URL) throws {
        do { try data.write(to: url, options: [.withoutOverwriting]) }
        catch let e as CocoaError where e.code == .fileWriteFileExists {
            throw AgentError.conflict("\(url.lastPathComponent) already exists. Nothing was overwritten.")
        }
    }
    /// "report.md" → "report 2.md" when taken. Keeps the extension.
    static func available(_ url: URL, taken: Set<String> = []) -> URL {
        var candidate = url, n = 2
        let ext = url.pathExtension, stem = url.deletingPathExtension().lastPathComponent
        while exists(candidate) || taken.contains(candidate.path(percentEncoded: false)) {
            candidate = url.deletingLastPathComponent().appending(path: ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}
