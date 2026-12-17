import Foundation

enum DocumentTools {
    static let all: [any AgentTool] = [listFiles, searchFiles, findRelevant, metadata, readDocument, summarize, compare, analyzeImage, extractScreenshotText, captureSelected, selectedWindow]

    static func read(_ id: String, _ name: String, _ summary: String, input: [ParamSpec], output: [String], capabilities: [Capability] = [.folderRead],
                     check: @escaping @Sendable (ToolArguments, ToolContext) async throws -> Void = { _, _ in },
                     run: @escaping @Sendable (ToolArguments, ToolContext) async throws -> ToolOutput) -> Tool {
        Tool(spec: .init(id: id, name: name, summary: summary, category: .read, input: input, output: output, capabilities: capabilities, risk: .scopedRead, timeout: 300),
             previewer: { a, c in try await check(a, c); return ChangePreview(summary: name) },
             executor: run,
             verifier: { _, o, _ in .ok(o.summary) })
    }
    static func urls(_ a: ToolArguments, _ c: ToolContext, _ key: String = "paths") throws -> [URL] {
        let list = try a.strings(key)
        guard !list.isEmpty else { throw AgentError.precondition("No files were provided.") }
        return try list.map { try FileTools.existing(c.scope.checkRead($0)) }
    }

    static let listFiles = read("listAuthorizedFiles", "List Files", "List files in an authorized folder.", input: [.req("folder")], output: ["paths", "text"],
        check: { a, c in _ = try c.scope.checkRead(try a.str("folder")) },
        run: { a, c in
            let files = try FileOrganizer.inventory(c.scope.checkRead(try a.str("folder")))
            return ToolOutput(summary: "Found \(files.count) files", data: ["paths": .array(files.map { .string($0.path(percentEncoded: false)) }), "text": .string(files.map(\.lastPathComponent).joined(separator: "\n"))])
        })

    static let searchFiles = read("searchIndexedFiles", "Search Indexed Files", "Hybrid keyword + semantic search over authorized, indexed files.", input: [.req("query")], output: ["text", "paths"],
        run: { a, c in
            let hits = try await c.services.retriever.search(try a.str("query"), scope: c.scope)
            let text = hits.isEmpty ? "No matching indexed content was found." : hits.map { "\($0.fileName)\($0.page.map { " (p. \($0))" } ?? ""): \($0.text.prefix(200))" }.joined(separator: "\n\n")
            var seen = Set<String>()
            return ToolOutput(summary: "\(hits.count) matching passages", data: ["text": .string(text), "paths": .array(hits.map(\.path).filter { seen.insert($0).inserted }.map(JSONValue.string))])
        })

    static let findRelevant = read("findRelevantDocuments", "Find Relevant Documents", "Answer a question from indexed documents with citations.", input: [.req("query")], output: ["text"],
        run: { a, c in
            let q = try a.str("query")
            let hits = try await c.services.retriever.search(q, scope: c.scope, limit: 6)
            guard !hits.isEmpty else { return ToolOutput(summary: "No relevant documents", data: ["text": .string("No relevant indexed documents were found.")]) }
            let r = try await DocumentIntelligence(router: c.services.router).answer(q, hits: hits)
            let refs = r.citations.map { "[\($0.id)] \($0.label)" }.joined(separator: "\n")
            return ToolOutput(summary: "Answered from \(r.citations.count) sources", data: ["text": .string(r.text + "\n\n**Sources**\n" + refs)])
        })

    static let metadata = read("getFileMetadata", "Get File Metadata", "Read size, type and dates of an authorized file.", input: [.req("path")], output: ["text"],
        check: { a, c in _ = try FileTools.existing(c.scope.checkRead(try a.str("path"))) },
        run: { a, c in
            let u = try c.scope.checkRead(try a.str("path"))
            let v = try u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .localizedTypeDescriptionKey])
            let t = "\(u.lastPathComponent)\nType: \(v.localizedTypeDescription ?? "unknown")\nSize: \(ByteCountFormatter.string(fromByteCount: Int64(v.fileSize ?? 0), countStyle: .file))\nModified: \(v.contentModificationDate?.formatted() ?? "unknown")"
            return ToolOutput(summary: "Read metadata", data: ["text": .string(t)])
        })

    static let readDocument = read("readSelectedDocument", "Read Document", "Extract text from authorized documents.", input: [.req("paths", .stringList)], output: ["text"],
        check: { a, c in _ = try urls(a, c) },
        run: { a, c in
            var parts: [String] = []
            for u in try urls(a, c) { parts.append("## \(u.lastPathComponent)\n" + (try await DocumentExtractor.extract(u)).text) }
            return ToolOutput(summary: "Read \(parts.count) document(s)", data: ["text": .string(parts.joined(separator: "\n\n"))])
        })

    static func summaryTool(_ id: String, _ name: String, _ summary: String, instruction: String) -> Tool {
        read(id, name, summary, input: [.req("paths", .stringList), .opt("instruction")], output: ["text"],
            check: { a, c in _ = try urls(a, c) },
            run: { a, c in
                let r = try await DocumentIntelligence(router: c.services.router).summarize(try urls(a, c), instruction: a["instruction"]?.string ?? instruction)
                var text = r.text + "\n\n**Sources**\n" + r.citations.map { "[\($0.id)] \($0.label)" }.joined(separator: "\n")
                if !r.warnings.isEmpty { text += "\n\n**Coverage notes**\n" + r.warnings.map { "- \($0)" }.joined(separator: "\n") }
                return ToolOutput(summary: "\(name) complete", data: ["text": .string(text)])
            })
    }
    static let summarize = summaryTool("summarizeDocument", "Summarize Documents", "Summarize authorized documents with page citations.", instruction: "Summarize these sources. Cover the main points of each document.")
    static let compare = summaryTool("compareDocuments", "Compare Documents", "Compare authorized documents with citations.", instruction: "Compare these documents: list agreements, differences, and any contradictions.")

    static let analyzeImage = read("analyzeImage", "Analyze Image", "Answer a question about an authorized image using OCR and, if installed, a local vision model.", input: [.req("path"), .opt("question")], output: ["text"],
        check: { a, c in _ = try FileTools.existing(c.scope.checkRead(try a.str("path"))) },
        run: { a, c in
            let img = try OCREngine.load(c.scope.checkRead(try a.str("path")))
            let ocr = try await OCREngine.analyze(img)
            var visual: String?
            if let v = await c.services.router.vision() { visual = try await v.describeScreen(img) }
            let text = try await c.services.router.complete(PromptBuilder.screen(question: a["question"]?.string ?? "What is in this image?", ocr: ocr.text, accessibility: nil, visual: visual))
            return ToolOutput(summary: "Analyzed image", data: ["text": .string(text)])
        })

    static let extractScreenshotText = read("extractScreenshotText", "Extract Screenshot Text", "OCR the selected capture or an authorized image.", input: [.opt("path")], output: ["text"], capabilities: [.screenCapture],
        run: { a, c in
            let img: ImageBox
            if let p = a["path"]?.string { img = try OCREngine.load(c.scope.checkRead(p)) }
            else if let s = await c.services.screen.current() { img = s.image }
            else { throw AgentError.manualHandoff("Select a window in Screen Intelligence first.") }
            let r = try await OCREngine.analyze(img)
            return ToolOutput(summary: "Recognized \(r.lines.count) lines", data: ["text": .string(r.text)])
        })

    static let selectedWindow = read("getSelectedWindow", "Get Selected Window", "Describe the capture the user has selected.", input: [], output: ["text"], capabilities: [.screenCapture],
        run: { _, c in
            let s = await c.services.screen.current()
            return ToolOutput(summary: s?.label ?? "Nothing selected", data: ["text": .string(s?.label ?? "No window is selected.")])
        })

    static let captureSelected = read("captureSelectedWindow", "Capture Selected Window", "Use the window capture the user selected through the system picker. Cannot start a capture by itself.", input: [], output: ["text"], capabilities: [.screenCapture],
        run: { _, c in
            guard let s = await c.services.screen.current() else { throw AgentError.manualHandoff("Choose the window yourself in Screen Intelligence. AgentMac does not pick windows for you.") }
            let r = try await OCREngine.analyze(s.image)
            return ToolOutput(summary: s.label, data: ["text": .string(r.text)])
        })
}
