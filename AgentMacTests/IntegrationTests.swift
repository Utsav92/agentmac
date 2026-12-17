import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import AgentMac

let devModels = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: ".build/models")
func devModel(_ folder: String) -> URL { devModels.appending(path: folder, directoryHint: .isDirectory) }
func hasDevModel(_ folder: String) -> Bool { FileManager.default.fileExists(atPath: devModel(folder).appending(path: "model.safetensors").path) }

@Suite struct RetrievalIntegrationTests {
    let t = TempDir()
    func retriever() throws -> HybridRetriever { try HybridRetriever(path: ":memory:") { AppleNLEmbeddingProvider() } }

    @Test func indexSearchIncrementalRemove() async throws {
        t.file("ml.txt", "Gradient descent trains neural networks for machine learning classification.")
        t.file("cake.txt", "Whisk the butter and sugar, fold in flour, bake the sponge for forty minutes.")
        t.pdf("trip.pdf", pages: ["Flight itinerary.", "Hotel booking in Lisbon for four nights in May."])
        let r = try retriever()
        #expect(try await r.index(root: t.url, scope: t.scope).indexed == 3)
        #expect(try await r.index(root: t.url, scope: t.scope).unchanged == 3)
        let hits = try await r.search("hotel Lisbon", scope: t.scope)
        #expect(hits.first?.fileName == "trip.pdf" && hits.first?.page == 2)
        try FileManager.default.removeItem(at: t.url.appending(path: "cake.txt"))
        #expect(try await r.index(root: t.url, scope: t.scope).removed == 1)
    }
    @Test func searchIsPermissionAware() async throws {
        t.file("a/public.txt", "quarterly budget for the garden project")
        t.file("b/private.txt", "quarterly budget for the secret project")
        let r = try retriever()
        _ = try await r.index(root: t.url, scope: t.scope)
        let narrow = ResourceScope(readRoots: [t.path + "/a"])
        #expect(try await r.search("quarterly budget", scope: narrow).map(\.fileName) == ["public.txt"])
        #expect(try await r.search("quarterly budget", scope: ResourceScope()).isEmpty)
    }
    @Test func vectorsFromAnotherModelAreNotCompared() async throws {
        final class Box: @unchecked Sendable { var e: any EmbeddingProvider = FakeEmbedder(id: "a") }
        let box = Box()
        let r = try HybridRetriever(path: ":memory:") { box.e }
        t.file("x.txt", "zebra")
        _ = try await r.index(root: t.url, scope: t.scope)
        box.e = FakeEmbedder(id: "b")
        #expect(try await r.search("unrelatedword", scope: t.scope).isEmpty)
        #expect(try await r.index(root: t.url, scope: t.scope).indexed == 1)
    }
}

@Suite struct PersistenceTests {
    @Test func conversationSurvivesReopen() throws {
        let t = TempDir(), url = t.url.appending(path: "test.store")
        do {
            let ctx = ModelContext(try Store.container(url: url))
            let c = Conversation(title: "Budget")
            ctx.insert(c)
            let m = Message(role: "user", content: "hello", citations: [Citation(id: 1, path: "/a", fileName: "a", page: 2, snippet: "s")])
            ctx.insert(m); m.conversation = c
            try ctx.save()
        }
        let ctx = ModelContext(try Store.container(url: url))
        let c = try #require(try ctx.fetch(FetchDescriptor<Conversation>()).first)
        #expect(c.messages.first?.citations.first?.page == 2)
        ctx.delete(c); try ctx.save()
        #expect(try ctx.fetchCount(FetchDescriptor<Message>()) == 0)
    }
    @Test func memoryIsEncryptedExpiresAndRefusesSecrets() async throws {
        let container = try Store.container(url: nil), box = SecretBox(keys: StaticKeyProvider())
        let m = MemoryStore(modelContainer: container)
        try await m.add("Reports go in Markdown", type: .preference, source: "user", expires: nil, box: box)
        try await m.add("stale", type: .semantic, source: "user", expires: .distantPast, box: box)
        #expect(try await m.all(box: box).map(\.content) == ["Reports go in Markdown"])
        let raw = try ModelContext(container).fetch(FetchDescriptor<MemoryRecord>())
        #expect(!raw.contains { String(decoding: $0.sealedContent, as: UTF8.self).contains("Markdown") })
        await #expect(throws: AgentError.self) { try await m.add("password: hunter2", type: .semantic, source: "user", expires: nil, box: box) }
    }
}

@Suite struct WorkflowTests {
    let t = TempDir()
    @Test func templatesAreValid() throws {
        for w in WorkflowDefinition.templates { try w.validate(registry: .standard) }
    }
    @Test func organizerWorkflowEndToEnd() async throws {
        t.file("invoice_9.pdf"); t.file("lecture_3.txt")
        let h = try Harness(t, decisions: [.allowOnce])
        let e = WorkflowEngine(executor: h.executor, services: h.services, coordinator: ResourceCoordinator(), gate: PauseGate())
        let r = await e.run(WorkflowDefinition.templates[1], inputs: ["folder": .string(t.path)], scope: t.scope)
        #expect(r.error == nil && r.statuses.values.allSatisfy { $0 == "completed" })
        #expect(t.exists("Finance/invoice_9.pdf") && t.exists("Education/lecture_3.txt"))
    }
    @Test func conditionSkipsBranch() async throws {
        t.file("only.txt")
        let h = try Harness(t)
        let w = WorkflowDefinition(name: "c", nodes: [
            .init(id: "list", tool: "listAuthorizedFiles", arguments: ["folder": "$input.folder"], dependsOn: [], retries: 0, continueOnError: false, x: 0, y: 0),
            .init(id: "make", tool: "createFolder", arguments: ["path": "{{input.folder}}/never"], dependsOn: ["list"], retries: 0, continueOnError: false, condition: .init(node: "list", contains: "not-there", negate: false), x: 0, y: 0),
        ])
        let r = await WorkflowEngine(executor: h.executor, services: h.services, coordinator: ResourceCoordinator(), gate: PauseGate()).run(w, inputs: ["folder": .string(t.path)], scope: t.scope)
        #expect(r.statuses == ["list": "completed", "make": "skipped"])
    }
    @Test func loopIsBounded() async throws {
        let files = (0..<4).map { p(t.file("f\($0).txt")) }
        let h = try Harness(t)
        func w(_ max: Int) -> WorkflowDefinition { .init(name: "l", nodes: [.init(id: "meta", tool: "getFileMetadata", arguments: ["path": "$input.item"], dependsOn: [], retries: 0, continueOnError: false, loop: .init(over: "$input.files", maxIterations: max), x: 0, y: 0)]) }
        let e = WorkflowEngine(executor: h.executor, services: h.services, coordinator: ResourceCoordinator(), gate: PauseGate())
        #expect(await e.run(w(10), inputs: ["files": .array(files)], scope: t.scope).outputs["meta"]?["count"] == .number(4))
        #expect(await e.run(w(2), inputs: ["files": .array(files)], scope: t.scope).error?.contains("loop limit") == true)
    }
    @Test func importRejectsCyclesAndUnknownTools() throws {
        let bad = WorkflowDefinition(name: "x", nodes: [.init(id: "a", tool: "runShell", arguments: [:], dependsOn: [], retries: 0, continueOnError: false, x: 0, y: 0)])
        #expect(throws: AgentError.self) { try WorkflowDefinition.decodeValidated(JSONEncoder().encode(bad), registry: .standard) }
        var cyc = WorkflowDefinition.templates[1]
        cyc.nodes[0].dependsOn = ["move"]
        #expect(throws: AgentError.self) { try cyc.validate(registry: .standard) }
    }
    @Test func checkpointResumeSkipsCompletedSteps() async throws {
        let h = try Harness(t)
        let plan = AgentPlan(goal: "", steps: [.init(id: "a", tool: "listAuthorizedFiles", arguments: ["folder": "/does/not/exist"]), .init(id: "b", tool: "listAuthorizedFiles", arguments: ["folder": .string(t.path)], dependsOn: ["a"])])
        let out = await h.engine.run(plan, scope: t.scope, resume: Checkpoint(plan: plan, outputs: ["a": [:]]))
        #expect(out.state == .completed)
    }
}

/// Downloads BGE (~135 MB) through the app's own downloader. Opt-in: TEST_RUNNER_AGENTMAC_NET=1 Scripts/test.sh
@Suite(.enabled(if: ProcessInfo.processInfo.environment["AGENTMAC_NET"] == "1")) struct DownloaderNetworkTests {
    @Test func downloadVerifyLoadDelete() async throws {
        let t = TempDir(), d = ModelDownloader(root: t.url), m = ModelCatalog.find("bge-small-en")!
        await d.start(m)
        for _ in 0..<240 where !d.isInstalled(m) { try await Task.sleep(for: .seconds(1)) }
        #expect(d.isInstalled(m))
        #expect(t.exists("bge-small-en/1_Pooling/config.json") && !t.exists("bge-small-en/pytorch_model.bin"))
        #expect(try await d.verifyInstalled(m))
        let v = try await MLXEmbeddingProvider(identifier: "bge", directory: d.directory(m)).embedText(["hello"])
        #expect(v[0].count == 384)
        try await d.delete(m)
        #expect(!d.isInstalled(m))
    }
}

/// Real on-device inference. Each test is skipped (not passed) when its model is unavailable.
@Suite(.serialized) struct InferenceIntegrationTests {
    let t = TempDir()
    func router() -> ModelRouter {
        var dirs: [String: URL] = [:]
        if hasDevModel("mlx-community_Qwen3-0.6B-4bit") { dirs["qwen3-0.6b"] = devModel("mlx-community_Qwen3-0.6B-4bit") }
        if hasDevModel("mlx-community_SmolVLM2-500M-Video-Instruct-mlx") { dirs["smolvlm2-500m"] = devModel("mlx-community_SmolVLM2-500M-Video-Instruct-mlx") }
        return ModelRouter(downloader: ModelDownloader(root: t.url), extraModelDirs: dirs)
    }

    @Test(.enabled(if: AppleFoundationProvider.unavailableReason == nil)) func foundationModelStreams() async throws {
        let out = try await AppleFoundationProvider().generate([.init(role: .user, content: "What is the capital of Japan? Answer in one word.")], options: .init(temperature: 0, maxTokens: 30))
        #expect(out.localizedCaseInsensitiveContains("Tokyo"))
    }
    @Test(.enabled(if: hasDevModel("mlx-community_Qwen3-0.6B-4bit"))) func mlxLoadGenerateUnload() async throws {
        let p = try await router().provider(id: "qwen3-0.6b") as! MLXProvider
        let out = try await p.generate([.init(role: .user, content: "What is the capital of France? Answer in one word.")], options: .init(temperature: 0, maxTokens: 40))
        #expect(out.localizedCaseInsensitiveContains("Paris") && !out.contains("<think>"))
        #expect(await p.isLoaded)
        await p.unloadModel()
        #expect(!(await p.isLoaded))
    }
    @Test(.enabled(if: hasDevModel("mlx-community_Qwen3-0.6B-4bit"))) func cancellationIsResponsive() async throws {
        let p = try await router().provider(id: "qwen3-0.6b")
        try await p.loadModel()
        let task = Task { try await p.generate([.init(role: .user, content: "Count from 1 to 2000, every number.")], options: .init(temperature: 0, maxTokens: 6000)) }
        try await Task.sleep(for: .seconds(1.2))
        let start = ContinuousClock.now
        task.cancel()
        _ = await task.result
        #expect(ContinuousClock.now - start < .seconds(2))
    }
    @Test(.enabled(if: hasDevModel("mlx-community_SmolVLM2-500M-Video-Instruct-mlx"))) func visionModelSeesColor() async throws {
        let ctx = CGContext(data: nil, width: 384, height: 384, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 384, height: 384))
        let v = try #require(await router().vision())
        let out = try await v.answerVisualQuestion(ImageBox(image: ctx.makeImage()!), question: "What color is this image?")
        #expect(out.localizedCaseInsensitiveContains("red"))
    }
    @Test(.enabled(if: hasDevModel("BAAI_bge-small-en-v1.5"))) func bgeEmbeddingsRankByMeaning() async throws {
        let e = MLXEmbeddingProvider(identifier: "bge", directory: devModel("BAAI_bge-small-en-v1.5"))
        let v = try await e.embedText(["a puppy playing in the park", "a young dog running on grass", "quarterly corporate tax filing"])
        #expect(SimilaritySearch.cosine(v[0], v[1]) > SimilaritySearch.cosine(v[0], v[2]) + 0.1)
    }
    @Test(.enabled(if: AppleFoundationProvider.unavailableReason == nil)) func threePDFsToCitedSummary() async throws {
        let urls = [t.pdf("solar.pdf", pages: ["Solar panel prices fell 40 percent between 2020 and 2024 according to our procurement data."]),
                    t.pdf("wind.pdf", pages: ["Offshore wind turbines in the North Sea produced a record 12 terawatt hours last year."]),
                    t.pdf("battery.pdf", pages: ["Lithium iron phosphate batteries are now the default choice for grid storage projects."])]
        let r = try await DocumentIntelligence(router: router()).summarize(urls, instruction: "Summarize these three documents in one short paragraph each, citing sources.")
        #expect(r.text.count > 100)
        #expect(!r.citations.isEmpty && r.citations.allSatisfy { urls.map(\.lastPathComponent).contains($0.fileName) && $0.page == 1 })
    }
    @Test(.enabled(if: AppleFoundationProvider.unavailableReason == nil)) func screenshotToAnswer() async throws {
        let ocr = try await OCREngine.analyze(renderText(["Build failed", "Error: disk is full"]))
        let out = try await router().complete(PromptBuilder.screen(question: "What is the cause of the error shown? Answer briefly.", ocr: ocr.text, accessibility: nil, visual: nil), options: .init(temperature: 0, maxTokens: 120))
        #expect(out.localizedCaseInsensitiveContains("disk"))
    }
    @Test(.enabled(if: AppleFoundationProvider.unavailableReason == nil)) func reportWorkflowSavesAndVerifies() async throws {
        let pdf = t.pdf("notes.pdf", pages: ["Meeting notes. The launch date moved to March 3. Priya will update the press kit."])
        let h = try Harness(t, decisions: [.allowOnce])
        let plan = try #require(try TaskPlanner.template(.report, .init(request: "Create a report from these meeting notes", files: [pdf], outputFolder: t.url, approvedApps: [])))
        let out = await h.engine.run(plan, scope: t.scope)
        #expect(out.state == .completed, "\(out.error ?? "")")
        #expect(t.exists("AgentMac Report.md"))
    }
}
