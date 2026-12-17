import Foundation

struct SearchHit: Sendable, Identifiable {
    var id: Int
    var path: String
    var page: Int?
    var text: String
    var score: Double
    var fileName: String { URL(filePath: path).lastPathComponent }
}

struct IndexReport: Sendable {
    var indexed = 0, unchanged = 0, removed = 0, duplicates = 0
    var failures: [String] = []
}

/// Local hybrid index: FTS5 for keywords + exact cosine search over per-model vectors.
actor HybridRetriever {
    private let db: SQLiteDB
    private let embedder: @Sendable () async -> any EmbeddingProvider
    static let indexVersion = 2   // 2: images are indexed with classifier labels and detected objects

    init(path: String, embedder: @escaping @Sendable () async -> any EmbeddingProvider) throws {
        db = try SQLiteDB(path: path)
        self.embedder = embedder
        try db.exec("""
        CREATE TABLE IF NOT EXISTS documents(id INTEGER PRIMARY KEY, path TEXT UNIQUE NOT NULL, display_name TEXT NOT NULL,
          content_hash TEXT NOT NULL, modified REAL NOT NULL, extraction_status TEXT NOT NULL, index_version INTEGER NOT NULL, model TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS chunks(id INTEGER PRIMARY KEY, document_id INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
          chunk_index INTEGER NOT NULL, page INTEGER, text TEXT NOT NULL, token_count INTEGER NOT NULL, vector BLOB NOT NULL,
          UNIQUE(document_id, chunk_index));
        CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts USING fts5(text, content='chunks', content_rowid='id', tokenize='porter unicode61');
        CREATE TRIGGER IF NOT EXISTS chunks_ai AFTER INSERT ON chunks BEGIN INSERT INTO chunks_fts(rowid, text) VALUES (new.id, new.text); END;
        CREATE TRIGGER IF NOT EXISTS chunks_ad AFTER DELETE ON chunks BEGIN INSERT INTO chunks_fts(chunks_fts, rowid, text) VALUES('delete', old.id, old.text); END;
        """)
    }

    static func files(under root: URL) -> [URL] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path(percentEncoded: false), isDirectory: &isDir) else { return [] }
        if !isDir.boolValue { return [root] }
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        return e.compactMap { $0 as? URL }.filter {
            let v = try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return v?.isRegularFile == true && v?.isSymbolicLink != true && DocumentExtractor.supported.contains($0.pathExtension.lowercased())
        }
    }

    /// Incremental: unchanged files (same hash, model and index version) are skipped; vanished files are dropped.
    func index(root: URL, scope: ResourceScope, progress: (@Sendable (Int, Int) -> Void)? = nil) async throws -> IndexReport {
        _ = try scope.checkRead(root.path(percentEncoded: false))
        let e = await embedder()
        let model = e.modelIdentifier()
        var report = IndexReport(), seen = Set<String>()
        let files = Self.files(under: root)
        for (n, file) in files.enumerated() {
            try Task.checkCancellation()
            progress?(n, files.count)
            guard let url = try? scope.checkRead(file.path(percentEncoded: false)) else { continue }
            let path = url.path(percentEncoded: false)
            seen.insert(path)
            do {
                let hash = try Hashing.sha256(file: url)
                let row = try db.run("SELECT content_hash, model, index_version FROM documents WHERE path=?", [.text(path)]).first
                if let row, row.text(0) == hash, row.text(1) == model, row.int(2) == Self.indexVersion { report.unchanged += 1; continue }
                if try !db.run("SELECT 1 FROM documents WHERE content_hash=? AND path<>? AND model=?", [.text(hash), .text(path), .text(model)]).isEmpty { report.duplicates += 1 }
                let doc = try await DocumentExtractor.extract(url)
                let chunks = TextChunker.chunk(doc)
                let vectors = chunks.isEmpty ? [] : try await e.embedText(chunks.map { "\(url.deletingPathExtension().lastPathComponent)\n\($0.text)" })
                let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970) ?? 0
                try db.transaction {
                    try db.run("DELETE FROM documents WHERE path=?", [.text(path)])
                    try db.run("INSERT INTO documents(path, display_name, content_hash, modified, extraction_status, index_version, model) VALUES (?,?,?,?,?,?,?)",
                               [.text(path), .text(url.lastPathComponent), .text(hash), .double(mtime), .text(chunks.isEmpty ? "empty" : "ok"), .int(Self.indexVersion), .text(model)])
                    let id = db.lastInsertID
                    for (c, v) in zip(chunks, vectors) {
                        try db.run("INSERT INTO chunks(document_id, chunk_index, page, text, token_count, vector) VALUES (?,?,?,?,?,?)",
                                   [.int(id), .int(c.index), c.page.map { .int($0) } ?? .null, .text(c.text), .int(c.text.count / 3), .blob(v.withUnsafeBufferPointer { Data(buffer: $0) })])
                    }
                }
                report.indexed += 1
            } catch is CancellationError { throw CancellationError() }
            catch { report.failures.append("\(file.lastPathComponent): \(error.localizedDescription)") }
        }
        let rootPath = ResourceScope.canonical(root.path(percentEncoded: false)) ?? ""
        for r in try db.run("SELECT path FROM documents") where ResourceScope.isInside(r.text(0), rootPath) && !seen.contains(r.text(0)) {
            try db.run("DELETE FROM documents WHERE path=?", [r.text(0)].map { .text($0) })
            report.removed += 1
        }
        return report
    }

    /// FTS5 query built from bare terms, so user text can never inject query syntax.
    static func ftsQuery(_ q: String) -> String {
        let stop: Set<String> = ["the", "a", "an", "of", "in", "on", "for", "to", "and", "or", "is", "are", "was", "find", "every", "all", "my", "me", "that", "which", "file", "files", "containing", "mentioning", "about", "with", "what", "show"]
        let words = q.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let kept = words.filter { !stop.contains($0) }
        return (kept.isEmpty ? words : kept).map { "\"\($0)\"" }.joined(separator: " OR ")
    }

    /// Permission-aware: only chunks whose document path is inside `scope` are candidates.
    func search(_ query: String, scope: ResourceScope, limit: Int = 8) async throws -> [SearchHit] {
        let e = await embedder()
        let model = e.modelIdentifier()
        let allowed = Set(try db.run("SELECT id, path FROM documents").filter { (try? scope.checkRead($0.text(1))) != nil }.map { $0.int(0) })
        guard !allowed.isEmpty else { return [] }
        var keyword: [Int] = []
        let fts = Self.ftsQuery(query)
        if !fts.isEmpty {
            keyword = try db.run("SELECT c.id, c.document_id FROM chunks_fts f JOIN chunks c ON c.id=f.rowid WHERE chunks_fts MATCH ? ORDER BY bm25(chunks_fts) LIMIT 400", [.text(fts)])
                .filter { allowed.contains($0.int(1)) }.prefix(50).map { $0.int(0) }
        }
        let qv = try await e.embedText([query])[0]
        var scored: [(Int, Float)] = []
        // Only vectors produced by the same embedding model are comparable.
        for r in try db.run("SELECT c.id, c.document_id, c.vector FROM chunks c JOIN documents d ON d.id=c.document_id WHERE d.model=?", [.text(model)]) where allowed.contains(r.int(1)) {
            try Task.checkCancellation()
            let v = r.blob(2).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            scored.append((r.int(0), SimilaritySearch.cosine(qv, v)))
        }
        let vector = scored.sorted { $0.1 > $1.1 }.prefix(50).map(\.0)
        return try SimilaritySearch.fuse([keyword, vector]).prefix(limit).compactMap { hit in
            try db.run("SELECT d.path, c.page, c.text FROM chunks c JOIN documents d ON d.id=c.document_id WHERE c.id=?", [.int(hit.id)]).first
                .map { SearchHit(id: hit.id, path: $0.text(0), page: $0.isNull(1) ? nil : $0.int(1), text: $0.text(2), score: hit.score) }
        }
    }

    func remove(under root: String) throws {
        let c = ResourceScope.canonical(root) ?? root
        for r in try db.run("SELECT path FROM documents") where ResourceScope.isInside(r.text(0), c) {
            try db.run("DELETE FROM documents WHERE path=?", [.text(r.text(0))])
        }
    }
    func clear() throws {
        try db.run("DELETE FROM documents")
        try db.exec("INSERT INTO chunks_fts(chunks_fts) VALUES('rebuild'); VACUUM;")
    }
    func stats() throws -> (documents: Int, chunks: Int) {
        (try db.run("SELECT count(*) FROM documents")[0].int(0), try db.run("SELECT count(*) FROM chunks")[0].int(0))
    }
}
