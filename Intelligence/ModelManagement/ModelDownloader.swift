import CryptoKit
import Foundation

/// Downloads a catalog model at its pinned commit and verifies every file against the hub manifest.
actor ModelDownloader {
    enum Phase: Sendable, Equatable { case idle, downloading(Double), paused(Double), verifying, installed, failed(String) }
    struct RemoteFile: Sendable { var path: String; var size: Int; var sha256: String?; var gitOID: String; var repo = ""; var revision = ""; var remotePath = "" }

    static let allowedExtensions: Set<String> = ["json", "txt", "safetensors", "jinja", "model"]

    private let root: URL
    private var tasks: [String: Task<Void, Never>] = [:]
    private var progress: [String: Double] = [:]
    private var onChange: (@Sendable (String, Phase) -> Void)?
    init(root: URL) { self.root = root }
    func observe(_ f: @escaping @Sendable (String, Phase) -> Void) { onChange = f }

    nonisolated func directory(_ m: ModelDescriptor) -> URL { root.appending(path: m.id, directoryHint: .isDirectory) }
    nonisolated func isInstalled(_ m: ModelDescriptor) -> Bool {
        FileManager.default.fileExists(atPath: directory(m).appending(path: ".verified").path(percentEncoded: false))
    }

    static func isSafe(path: String) -> Bool {
        if path == "1_Pooling/config.json" { return true }   // the one nested file sentence-embedding models need
        return !path.contains("..") && !path.hasPrefix("/") && !path.contains("/") && !path.hasPrefix(".")
            && allowedExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// Core ML models are folders. Only the data files of a compiled `.mlmodelc` are accepted, plus top-level JSON.
    static func isSafeCoreML(path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }) else { return false }
        let ext = (path as NSString).pathExtension.lowercased()
        if parts.count == 1 { return ext == "json" }
        return parts[0].hasSuffix(".mlmodelc") && ["bin", "mil", "json", "mlmodel"].contains(ext)
    }

    func manifest(_ m: ModelDescriptor) async throws -> [RemoteFile] {
        if let sub = m.subdirectory {
            var files = try await tree(m.repo, m.revision, under: sub + "/").filter { Self.isSafeCoreML(path: $0.path) }
            if let c = m.companion {
                let extra = try await tree(c.repo, c.revision).filter { c.files.contains($0.path) }
                guard extra.count == c.files.count else { throw AgentError.failed("\(c.repo) is missing files AgentMac needs.") }
                files += extra
            }
            return files
        }
        return try await tree(m.repo, m.revision).filter { Self.isSafe(path: $0.path) && $0.path != "onnx" }
    }

    /// Lists a repository at a pinned commit. With `under`, returns that folder's files with the prefix stripped from `path`.
    private func tree(_ repo: String, _ revision: String, under prefix: String = "") async throws -> [RemoteFile] {
        let folder = prefix.isEmpty ? "" : "/" + prefix.dropLast()
        let url = URL(string: "https://huggingface.co/api/models/\(repo)/tree/\(revision)\(folder)?recursive=true")!
        let (data, resp) = try await URLSession.shared.data(from: url)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw AgentError.failed("Model host returned an error for \(repo).") }
        struct Entry: Decodable { struct LFS: Decodable { var oid: String; var size: Int }; var type: String; var path: String; var size: Int; var oid: String; var lfs: LFS? }
        return try JSONDecoder().decode([Entry].self, from: data)
            .filter { $0.type == "file" && $0.path.hasPrefix(prefix) }
            .map { RemoteFile(path: String($0.path.dropFirst(prefix.count)), size: $0.lfs?.size ?? $0.size, sha256: $0.lfs?.oid, gitOID: $0.oid, repo: repo, revision: revision, remotePath: $0.path) }
    }

    static func verify(_ url: URL, _ f: RemoteFile) throws -> Bool {
        if let sha = f.sha256 { return try Hashing.sha256(file: url) == sha }
        let d = try Data(contentsOf: url)
        var h = Insecure.SHA1()
        h.update(data: Data("blob \(d.count)\0".utf8)); h.update(data: d)
        return h.finalize().map { String(format: "%02x", $0) }.joined() == f.gitOID
    }

    func start(_ m: ModelDescriptor) {
        guard tasks[m.id] == nil else { return }
        tasks[m.id] = Task { await self.run(m) }
    }
    func pause(_ m: ModelDescriptor) {
        tasks[m.id]?.cancel(); tasks[m.id] = nil
        onChange?(m.id, .paused(progress[m.id] ?? 0))
    }

    private func report(_ id: String, _ p: Double) {
        guard tasks[id] != nil else { return }
        progress[id] = p; onChange?(id, .downloading(p))
    }

    private func run(_ m: ModelDescriptor) async {
        let dir = directory(m)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            onChange?(m.id, .downloading(progress[m.id] ?? 0))
            let files = try await manifest(m)
            let total = Double(max(1, files.reduce(0) { $0 + $1.size }))
            var done = 0
            for f in files {
                try Task.checkCancellation()
                let dest = dir.appending(path: f.path)
                if FileManager.default.fileExists(atPath: dest.path(percentEncoded: false)), try Self.verify(dest, f) { done += f.size; continue }
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                let base = done, id = m.id
                try await fetch(f, to: dest) { bytes in Task { await self.report(id, Double(base + bytes) / total) } }
                guard try Self.verify(dest, f) else {
                    try? FileManager.default.removeItem(at: dest)
                    throw AgentError.verificationFailed("checksum mismatch for \(f.path); the file was deleted.")
                }
                done += f.size
            }
            onChange?(m.id, .verifying)
            try Data(m.revision.utf8).write(to: dir.appending(path: ".verified"))
            tasks[m.id] = nil
            onChange?(m.id, .installed)
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch {
            tasks[m.id] = nil
            onChange?(m.id, .failed(error.localizedDescription))
        }
    }

    /// Appends to a `.partial` file using HTTP Range, so pause/resume and relaunches keep progress.
    private func fetch(_ f: RemoteFile, to dest: URL, onBytes: @escaping @Sendable (Int) -> Void) async throws {
        let part = dest.appendingPathExtension("partial")
        let fm = FileManager.default
        if !fm.fileExists(atPath: part.path(percentEncoded: false)) { fm.createFile(atPath: part.path(percentEncoded: false), contents: nil) }
        let handle = try FileHandle(forWritingTo: part)
        defer { try? handle.close() }
        var offset = Int(try handle.seekToEnd())
        let chunk = 16 << 20
        while offset < f.size {
            try Task.checkCancellation()
            var req = URLRequest(url: URL(string: "https://huggingface.co/\(f.repo)/resolve/\(f.revision)/\(f.remotePath)")!)
            let end = min(offset + chunk, f.size) - 1
            req.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
            req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            let request = req
            let (data, code) = try await Self.withRetries {
                let (data, resp) = try await URLSession.shared.data(for: request)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code == 429 || (500...599).contains(code) { throw URLError(.badServerResponse) }
                return (data, code)
            }
            if code == 200, data.count == f.size { try handle.truncate(atOffset: 0); try handle.write(contentsOf: data); offset = f.size }
            else if code == 206, !data.isEmpty { try handle.write(contentsOf: data); offset += data.count }
            else { throw AgentError.failed("Download of \(f.path) failed (HTTP \(code)).") }
            onBytes(offset)
        }
        try handle.close()
        try fm.moveItem(at: part, to: dest)
    }

    /// A multi-gigabyte download should survive a dropped connection. Retries network errors with backoff; never retries a cancellation.
    static func withRetries<T: Sendable>(attempts: Int = 6, baseDelay: Duration = .seconds(1), _ body: @Sendable () async throws -> T) async throws -> T {
        for attempt in 0..<(attempts - 1) {
            do { return try await body() }
            catch let e as URLError where e.code != .cancelled {
                try await Task.sleep(for: baseDelay * (1 << attempt))
            }
        }
        return try await body()
    }

    func verifyInstalled(_ m: ModelDescriptor) async throws -> Bool {
        for f in try await manifest(m) where !(try Self.verify(directory(m).appending(path: f.path), f)) { return false }
        return true
    }
    func delete(_ m: ModelDescriptor) throws {
        tasks[m.id]?.cancel(); tasks[m.id] = nil; progress[m.id] = nil
        try FileManager.default.removeItem(at: directory(m))
        onChange?(m.id, .idle)
    }
}
