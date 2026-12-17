import Foundation

struct PlannedMove: Sendable, Identifiable, Hashable {
    var id: String { source }
    var source: String
    var destination: String
    var fingerprint: String
    var reason: String
    var include = true
    var json: JSONValue { .object(["source": .string(source), "destination": .string(destination), "fingerprint": .string(fingerprint)]) }
}

struct DuplicateGroup: Sendable, Identifiable { var id: String; var paths: [String]; var bytes: Int }

enum GroupingMode: String, CaseIterable, Sendable, Identifiable {
    case category = "By category", date = "By month", type = "By file type", project = "By project name"
    var id: String { rawValue }
}

enum FileOrganizer {
    static func inventory(_ folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
            .filter {
                let v = try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                return v?.isRegularFile == true && v?.isSymbolicLink != true && !["download", "crdownload", "part"].contains($0.pathExtension.lowercased())
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private static let keywords: [(String, [String])] = [
        ("Finance", ["invoice", "receipt", "expense", "expenses", "budget", "tax", "bank", "statement", "payroll", "bill", "payment", "amount due"]),
        ("Education", ["lecture", "notes", "syllabus", "course", "homework", "assignment", "class", "exam", "thesis"]),
        ("Research", ["paper", "abstract", "arxiv", "research", "study", "dataset", "references"]),
        ("Career", ["resume", "cv", "cover letter", "offer letter"]),
        ("Projects", ["project", "design", "spec", "roadmap", "mockup", "proposal", "wireframe"]),
    ]

    static func classify(name: String, ext: String, contentSample: String) -> (folder: String, reason: String) {
        let n = name.lowercased()
        if ["screenshot", "screen shot", "cleanshot", "screen recording"].contains(where: n.hasPrefix) { return ("Screenshots", "file name") }
        if ["dmg", "pkg"].contains(ext) { return ("Installers", "file type") }
        if ["zip", "gz", "tar", "7z", "rar"].contains(ext) { return ("Archives", "file type") }
        let words = " " + n.split { !$0.isLetter }.joined(separator: " ") + " "
        for (folder, keys) in keywords { if let k = keys.first(where: { words.contains(" \($0) ") }) { return (folder, "name contains “\(k)”") } }
        let sample = contentSample.lowercased()
        let best = keywords.map { f, keys in (f, keys.filter(sample.contains)) }.max { $0.1.count < $1.1.count }
        if let best, best.1.count >= 2 { return (best.0, "content mentions \(best.1.prefix(2).joined(separator: ", "))") }
        switch ext {
        case "png", "jpg", "jpeg", "heic", "gif", "webp", "tiff": return ("Images", "file type")
        case "mp4", "mov", "mkv": return ("Videos", "file type")
        case "mp3", "m4a", "wav", "flac": return ("Audio", "file type")
        case "xlsx", "csv", "numbers": return ("Spreadsheets", "file type")
        case "pdf", "docx", "txt", "md", "rtf", "pages": return ("Documents", "file type")
        default: return ("Other", "no strong signal")
        }
    }

    static func propose(folder: URL, mode: GroupingMode) async throws -> [PlannedMove] {
        var moves: [PlannedMove] = [], taken = Set<String>()
        let month = DateFormatter(); month.dateFormat = "yyyy-MM"
        for file in try inventory(folder) {
            try Task.checkCancellation()
            let ext = file.pathExtension.lowercased()
            var target: String, reason: String
            switch mode {
            case .type: target = ext.isEmpty ? "No extension" : ext.uppercased(); reason = "file type"
            case .date:
                let d = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .now
                target = month.string(from: d); reason = "modified date"
            case .project:
                let token = file.deletingPathExtension().lastPathComponent.split { "_- .".contains($0) }.first.map(String.init) ?? "Other"
                target = token.capitalized; reason = "shared name prefix"
            case .category:
                var sample = ""
                if ["txt", "md", "pdf", "docx", "rtf", "csv"].contains(ext),
                   ((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) < 20 << 20 {
                    sample = String(((try? await DocumentExtractor.extract(file, maxPages: 2))?.text ?? "").prefix(4000))
                }
                (target, reason) = classify(name: file.deletingPathExtension().lastPathComponent, ext: ext, contentSample: sample)
            }
            guard let fp = SafeFS.fingerprint(file) else { continue }
            let dest = SafeFS.available(folder.appending(path: target).appending(path: file.lastPathComponent), taken: taken)
            taken.insert(dest.path(percentEncoded: false))
            moves.append(PlannedMove(source: file.path(percentEncoded: false), destination: dest.path(percentEncoded: false), fingerprint: fp, reason: reason))
        }
        return moves
    }

    static func duplicates(in folder: URL) throws -> [DuplicateGroup] {
        var bySize: [Int: [URL]] = [:]
        for f in try inventory(folder) {
            if let s = try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize, s > 0 { bySize[s, default: []].append(f) }
        }
        var out: [DuplicateGroup] = []
        for (size, files) in bySize where files.count > 1 {
            var byHash: [String: [String]] = [:]
            for f in files { byHash[try Hashing.sha256(file: f), default: []].append(f.path(percentEncoded: false)) }
            out += byHash.filter { $0.value.count > 1 }.map { DuplicateGroup(id: $0.key, paths: $0.value.sorted(), bytes: size) }
        }
        return out.sorted { $0.bytes > $1.bytes }
    }
}

enum OrganizerTools {
    static let all: [any AgentTool] = [classify, moveApproved]

    static let classify = Tool(
        spec: .init(id: "classifyDocuments", name: "Propose Organization", summary: "Inventory a folder and propose destination subfolders. Changes nothing.", category: .read, input: [.req("folder"), .opt("mode")], output: ["moves", "count"], capabilities: [.folderRead], risk: .scopedRead),
        previewer: { a, c in
            let u = try c.scope.checkRead(try a.str("folder"))
            return ChangePreview(summary: "Analyze \(u.lastPathComponent)")
        },
        executor: { a, c in
            let u = try c.scope.checkRead(try a.str("folder"))
            let mode = a["mode"]?.string.flatMap(GroupingMode.init(rawValue:)) ?? .category
            let moves = try await FileOrganizer.propose(folder: u, mode: mode)
            return ToolOutput(summary: "Proposed destinations for \(moves.count) files", data: ["moves": .array(moves.map(\.json)), "count": .number(Double(moves.count))])
        },
        verifier: { _, o, _ in .ok(o.summary) })

    static func parse(_ a: ToolArguments, _ c: ToolContext) throws -> [(URL, URL, String)] {
        guard let list = a["moves"]?.array, !list.isEmpty else { throw AgentError.precondition("There are no files to move.") }
        var seen = Set<String>()
        return try list.map { m in
            guard let s = m["source"]?.string, let d = m["destination"]?.string, let fp = m["fingerprint"]?.string else { throw AgentError.invalidArguments("each move needs source, destination and fingerprint.") }
            let src = try c.scope.checkWrite(s), dst = try c.scope.checkWrite(d)
            guard SafeFS.exists(src) else { throw AgentError.precondition("\(src.lastPathComponent) is missing.") }
            guard SafeFS.fingerprint(src) == fp else { throw AgentError.conflict("\(src.lastPathComponent) changed after the preview was made. Re-run the preview.") }
            guard !SafeFS.exists(dst), seen.insert(dst.path(percentEncoded: false)).inserted else { throw AgentError.conflict("\(dst.lastPathComponent) already exists at the destination. Nothing was moved.") }
            guard src.pathExtension == dst.pathExtension else { throw AgentError.invalidArguments("the extension of \(src.lastPathComponent) must be preserved.") }
            return (src, dst, fp)
        }
    }

    static let moveApproved = Tool(
        spec: .init(id: "moveApprovedFiles", name: "Move Files", summary: "Move a previewed, approved set of files. All-or-nothing: a failure rolls back completed moves.", category: .file, input: [.req("moves", .moves)], output: ["moved"], capabilities: [.folderWrite], risk: .reversibleChange, timeout: 600, undoable: true, idempotent: false),
        previewer: { a, c in
            let m = try parse(a, c)
            return ChangePreview(summary: "Move \(m.count) file\(m.count == 1 ? "" : "s")", items: m.map { .init(before: $0.0.path(percentEncoded: false), after: $0.1.path(percentEncoded: false)) }, consequences: "Files are moved into subfolders. Nothing is deleted or overwritten. You can undo this from Activity.")
        },
        executor: { a, c in
            let moves = try parse(a, c)
            var done: [(URL, URL)] = [], made: [URL] = []
            do {
                for (src, dst, _) in moves {
                    try Task.checkCancellation()
                    let parent = dst.deletingLastPathComponent()
                    if !SafeFS.exists(parent) {
                        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
                        made.append(parent)
                    }
                    try SafeFS.moveExclusive(src, dst)
                    done.append((src, dst))
                }
            } catch {
                var stuck: [String] = []
                for (src, dst) in done.reversed() { do { try SafeFS.moveExclusive(dst, src) } catch { stuck.append(dst.lastPathComponent) } }
                for d in made.reversed() where (try? FileManager.default.contentsOfDirectory(atPath: d.path(percentEncoded: false)))?.isEmpty == true { try? FileManager.default.removeItem(at: d) }
                if error is CancellationError, stuck.isEmpty { throw error }
                throw AgentError.failed(stuck.isEmpty ? "\(error.localizedDescription) All \(done.count) completed moves were rolled back." : "\(error.localizedDescription) Partial completion: these files could not be moved back: \(stuck.joined(separator: ", "))")
            }
            for d in made { try await FileTools.record(c, "mkdir", "", d) }
            for (src, dst) in done { try await FileTools.record(c, "move", src.path(percentEncoded: false), dst) }
            return ToolOutput(summary: "Moved \(done.count) files", data: ["moved": .number(Double(done.count))])
        },
        verifier: { a, _, _ in
            for m in a["moves"]?.array ?? [] {
                guard let s = m["source"]?.string, let d = m["destination"]?.string, let fp = m["fingerprint"]?.string else { continue }
                guard !SafeFS.exists(URL(filePath: s)), SafeFS.fingerprint(URL(filePath: d)) == fp else { throw AgentError.verificationFailed("\(URL(filePath: d).lastPathComponent) is not the file that was approved") }
            }
            return .ok("Every file is at its approved destination with the same identity")
        })
}
