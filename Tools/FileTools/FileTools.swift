import Foundation

enum FileTools {
    static let all: [any AgentTool] = [createFolder, copyFile, moveFile, renameFile, createText, createReport, exportCSV, exportJSON, moveToTrash]

    static func record(_ ctx: ToolContext, _ type: String, _ src: String, _ dest: URL) async throws {
        try await ctx.services.store.recordFileOp(batch: ctx.taskID, type: type, source: src, destination: dest.path(percentEncoded: false), fingerprint: SafeFS.fingerprint(dest) ?? "")
    }
    static func newTarget(_ path: String, _ ctx: ToolContext) throws -> URL {
        let url = try ctx.scope.checkWrite(path)
        guard !SafeFS.exists(url) else { throw AgentError.conflict("\(url.lastPathComponent) already exists. Choose another name; AgentMac does not overwrite files.") }
        return url
    }
    static func existing(_ url: URL) throws -> URL {
        guard SafeFS.exists(url) else { throw AgentError.precondition("\(url.lastPathComponent) does not exist.") }
        return url
    }

    static let createFolder = Tool(
        spec: .init(id: "createFolder", name: "Create Folder", summary: "Create a new folder inside an authorized folder.", category: .file, input: [.req("path")], output: ["path"], capabilities: [.folderWrite], risk: .reversibleChange, undoable: true),
        previewer: { a, c in
            let u = try newTarget(try a.str("path"), c)
            return ChangePreview(summary: "Create folder “\(u.lastPathComponent)”", destination: u.path(percentEncoded: false), consequences: "A new empty folder is created.")
        },
        executor: { a, c in
            let u = try newTarget(try a.str("path"), c)
            try FileManager.default.createDirectory(at: u, withIntermediateDirectories: false)
            try await record(c, "mkdir", "", u)
            return ToolOutput(summary: "Created \(u.lastPathComponent)", data: ["path": .string(u.path(percentEncoded: false))])
        },
        verifier: { _, o, _ in
            var dir: ObjCBool = false
            guard let p = o.data["path"]?.string, FileManager.default.fileExists(atPath: p, isDirectory: &dir), dir.boolValue, FileManager.default.isReadableFile(atPath: p) else { throw AgentError.verificationFailed("the folder is not present") }
            return .ok("Folder exists at \(p)")
        })

    static func transfer(id: String, name: String, copy: Bool) -> Tool {
        Tool(
            spec: .init(id: id, name: name, summary: copy ? "Copy a file to a new path without overwriting." : "Move a file to a new path without overwriting.", category: .file, input: [.req("source"), .req("destination")], output: ["path", "sha256"], capabilities: [.folderRead, .folderWrite], risk: .reversibleChange, undoable: true, idempotent: false),
            previewer: { a, c in
                let s = try existing(copy ? c.scope.checkRead(try a.str("source")) : c.scope.checkWrite(try a.str("source")))
                let d = try newTarget(try a.str("destination"), c)
                return ChangePreview(summary: "\(copy ? "Copy" : "Move") \(s.lastPathComponent)", destination: d.deletingLastPathComponent().path(percentEncoded: false),
                                     items: [.init(before: s.path(percentEncoded: false), after: d.path(percentEncoded: false))],
                                     consequences: copy ? "A new copy is created. The original is untouched." : "The file leaves its current location.")
            },
            executor: { a, c in
                let s = try existing(copy ? c.scope.checkRead(try a.str("source")) : c.scope.checkWrite(try a.str("source")))
                let d = try newTarget(try a.str("destination"), c)
                let hash = try Hashing.sha256(file: s)
                if copy { try FileManager.default.copyItem(at: s, to: d) } else { try SafeFS.moveExclusive(s, d) }
                try await record(c, copy ? "copy" : "move", s.path(percentEncoded: false), d)
                return ToolOutput(summary: "\(copy ? "Copied" : "Moved") \(s.lastPathComponent)", data: ["path": .string(d.path(percentEncoded: false)), "sha256": .string(hash)])
            },
            verifier: { a, o, _ in
                guard let p = o.data["path"]?.string, let h = o.data["sha256"]?.string, try Hashing.sha256(file: URL(filePath: p)) == h else { throw AgentError.verificationFailed("destination content does not match the source") }
                if !copy, SafeFS.exists(URL(filePath: try a.str("source"))) { throw AgentError.verificationFailed("the source file is still present") }
                return .ok("Content verified at \(p)")
            })
    }
    static let copyFile = transfer(id: "copyFile", name: "Copy File", copy: true)
    static let moveFile = transfer(id: "moveFile", name: "Move File", copy: false)

    static let renameFile = Tool(
        spec: .init(id: "renameFile", name: "Rename File", summary: "Rename a file in place, keeping its extension.", category: .file, input: [.req("path"), .req("newName")], output: ["path"], capabilities: [.folderWrite], risk: .reversibleChange, undoable: true, idempotent: false),
        previewer: { a, c in
            let (s, d) = try renameTargets(a, c)
            return ChangePreview(summary: "Rename \(s.lastPathComponent)", items: [.init(before: s.lastPathComponent, after: d.lastPathComponent)], consequences: "Links that use the old name will no longer resolve.")
        },
        executor: { a, c in
            let (s, d) = try renameTargets(a, c)
            try SafeFS.moveExclusive(s, d)
            try await record(c, "rename", s.path(percentEncoded: false), d)
            return ToolOutput(summary: "Renamed to \(d.lastPathComponent)", data: ["path": .string(d.path(percentEncoded: false))])
        },
        verifier: { _, o, _ in
            guard let p = o.data["path"]?.string, SafeFS.exists(URL(filePath: p)) else { throw AgentError.verificationFailed("renamed file not found") }
            return .ok("File is at \(p)")
        })
    static func renameTargets(_ a: ToolArguments, _ c: ToolContext) throws -> (URL, URL) {
        let s = try existing(c.scope.checkWrite(try a.str("path")))
        var name = try a.str("newName")
        guard !name.contains("/"), !name.contains(":"), name != ".", name != "..", !name.isEmpty else { throw AgentError.invalidArguments("a new name cannot contain path separators.") }
        let ext = s.pathExtension
        if !ext.isEmpty, (name as NSString).pathExtension.lowercased() != ext.lowercased() { name += ".\(ext)" }
        return (s, try newTarget(s.deletingLastPathComponent().appending(path: name).path(percentEncoded: false), c))
    }

    static func writer(id: String, name: String, summary: String, input: [ParamSpec], render: @escaping @Sendable (ToolArguments) throws -> Data, check: @escaping @Sendable (Data) throws -> Void) -> Tool {
        Tool(
            spec: .init(id: id, name: name, summary: summary, category: .file, input: [.req("path")] + input, output: ["path"], capabilities: [.folderWrite, .documentCreation], risk: .reversibleChange, undoable: true, idempotent: false),
            previewer: { a, c in
                let u = try newTarget(try a.str("path"), c)
                let body = String(decoding: try render(a).prefix(4000), as: UTF8.self)
                return ChangePreview(summary: "Create “\(u.lastPathComponent)”", destination: u.deletingLastPathComponent().path(percentEncoded: false), items: [.init(before: "(new file)", after: body)], consequences: "A new file is created. No existing file is modified.")
            },
            executor: { a, c in
                let u = try newTarget(try a.str("path"), c)
                try SafeFS.createExclusive(try render(a), at: u)
                try await record(c, "create", "", u)
                return ToolOutput(summary: "Created \(u.lastPathComponent)", data: ["path": .string(u.path(percentEncoded: false))])
            },
            verifier: { a, o, _ in
                guard let p = o.data["path"]?.string else { throw AgentError.verificationFailed("no output path") }
                let d = try Data(contentsOf: URL(filePath: p))
                guard d == (try render(a)) else { throw AgentError.verificationFailed("file content differs from what was approved") }
                try check(d)
                return .ok("\(URL(filePath: p).lastPathComponent) written and read back (\(d.count) bytes)")
            })
    }
    static let createText = writer(id: "createTextDocument", name: "Create Text Document", summary: "Create a new plain-text file.", input: [.req("content")],
        render: { Data(try $0.str("content").utf8) }, check: { _ in })
    static let createReport = writer(id: "createMarkdownReport", name: "Create Markdown Report", summary: "Create a new Markdown report.", input: [.req("title"), .req("content")],
        render: { Data("# \(try $0.str("title"))\n\n\(try $0.str("content"))\n".utf8) },
        check: { guard String(decoding: $0, as: UTF8.self).hasPrefix("# ") else { throw AgentError.verificationFailed("report is missing its title") } })
    static let exportCSV = writer(id: "exportCSV", name: "Export CSV", summary: "Write rows to a new CSV file.", input: [.req("rows", .rows)],
        render: { Data(TabularExport.csv(try $0.rows("rows")).utf8) }, check: { guard !$0.isEmpty else { throw AgentError.verificationFailed("empty CSV") } })
    static let exportJSON = writer(id: "exportJSON", name: "Export JSON", summary: "Write a value to a new JSON file.", input: [.req("value", .json)],
        render: { try JSONValue.canonicalEncoder.encode($0["value"] ?? .null) }, check: { _ = try JSONSerialization.jsonObject(with: $0, options: .fragmentsAllowed) })

    static let moveToTrash = Tool(
        spec: .init(id: "moveToTrash", name: "Move to Trash", summary: "Move one file to the Trash. Never deletes permanently.", category: .file, input: [.req("path")], output: ["trashedPath"], capabilities: [.folderWrite], risk: .sensitiveChange, undoable: true, idempotent: false),
        previewer: { a, c in
            let s = try existing(c.scope.checkWrite(try a.str("path")))
            guard !c.scope.writeRoots.contains(where: { ResourceScope.canonical($0) == s.path(percentEncoded: false) }) else { throw AgentError.precondition("AgentMac will not trash an entire authorized folder.") }
            return ChangePreview(summary: "Move \(s.lastPathComponent) to the Trash", destination: "Trash", items: [.init(before: s.path(percentEncoded: false), after: "Trash")], consequences: "The item is removed from its folder. It can be restored until the Trash is emptied.")
        },
        executor: { a, c in
            let s = try existing(c.scope.checkWrite(try a.str("path")))
            let t = try c.services.trash(s)
            try await record(c, "trash", s.path(percentEncoded: false), t)
            return ToolOutput(summary: "Moved \(s.lastPathComponent) to the Trash", data: ["trashedPath": .string(t.path(percentEncoded: false))])
        },
        verifier: { a, o, _ in
            guard !SafeFS.exists(URL(filePath: try a.str("path"))), let t = o.data["trashedPath"]?.string, SafeFS.exists(URL(filePath: t)) else { throw AgentError.verificationFailed("the file is not in the Trash") }
            return .ok("Item is in the Trash")
        })
}
