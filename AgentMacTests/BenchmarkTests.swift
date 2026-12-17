import Foundation
import MLXLLM
import MLXLMCommon
import Testing
@testable import AgentMac

/// Measures real numbers on this Mac and writes Benchmarks/results.md. Run with Scripts/benchmark.sh.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["AGENTMAC_BENCH"] == "1"))
struct BenchmarkTests {
    func seconds(_ body: () async throws -> Void) async rethrows -> Double {
        let s = ContinuousClock.now; try await body(); return (ContinuousClock.now - s) / .seconds(1)
    }
    func f(_ v: Double, _ d: Int = 2) -> String { String(format: "%.\(d)f", v) }

    @Test func runAll() async throws {
        let t = TempDir()
        var rows: [(String, String, String)] = []
        let prompt = "Write five sentences explaining why the sky is blue."

        // Apple Foundation Models
        if AppleFoundationProvider.unavailableReason == nil {
            var first = 0.0, out = ""
            let start = ContinuousClock.now
            for try await piece in AppleFoundationProvider().stream([.init(role: .user, content: prompt)], options: .init(temperature: 0, maxTokens: 200)) {
                if out.isEmpty { first = (ContinuousClock.now - start) / .seconds(1) }
                out += piece
            }
            let total = (ContinuousClock.now - start) / .seconds(1)
            rows.append(("Foundation Models: first streamed text", "\(f(first)) s", "new session, after system model is resident"))
            rows.append(("Foundation Models: output rate", "\(f(Double(out.count) / (total - first), 0)) chars/s", "the framework does not expose token counts"))
        }
        // MLX Qwen3 0.6B 4-bit, with exact token counts from the runtime
        if hasDevModel("mlx-community_Qwen3-0.6B-4bit") {
            var container: ModelContainer?
            let load = try await seconds { container = try await LLMModelFactory.shared.loadContainer(configuration: .init(directory: devModel("mlx-community_Qwen3-0.6B-4bit"))) }
            let c = container!
            let info = try await c.perform { ctx -> (Double, Double, Int) in
                let input = try await ctx.processor.prepare(input: UserInput(chat: [.user(prompt)], additionalContext: ["enable_thinking": false]))
                let s = ContinuousClock.now
                var first: Double?, tps = 0.0, n = 0
                for await g in try MLXLMCommon.generate(input: input, parameters: GenerateParameters(maxTokens: 200, temperature: 0), context: ctx) {
                    if g.chunk != nil, first == nil { first = (ContinuousClock.now - s) / .seconds(1) }
                    if let i = g.info { tps = i.tokensPerSecond; n = i.generationTokenCount }
                }
                return (first ?? 0, tps, n)
            }
            rows.append(("Qwen3 0.6B 4-bit: model load", "\(f(load)) s", "from local disk"))
            rows.append(("Qwen3 0.6B 4-bit: first-token latency", "\(f(info.0)) s", "first run after load"))
            rows.append(("Qwen3 0.6B 4-bit: generation speed", "\(f(info.1, 0)) tokens/s", "\(info.2) tokens, temperature 0"))
        }
        // OCR
        let shot = renderText(["Export failed", "Error 28: No space left on device", "Free at least 2.4 GB and try again", "Retry    Cancel"])
        _ = try await OCREngine.recognizeLines(shot)
        var ocr: [Double] = []
        for _ in 0..<15 { ocr.append(try await seconds { _ = try await OCREngine.recognizeLines(shot) }) }
        rows.append(("Vision OCR latency (median)", "\(f(ocr.sorted()[7] * 1000, 0)) ms", "1000×560 image, 4 lines, 15 runs, warm"))
        if AppleFoundationProvider.unavailableReason == nil {
            let router = ModelRouter(downloader: ModelDownloader(root: t.url))
            let e2e = try await seconds {
                let r = try await OCREngine.analyze(shot)
                _ = try await router.complete(PromptBuilder.screen(question: "What does this error mean? One sentence.", ocr: r.text, accessibility: nil, visual: nil), options: .init(temperature: 0, maxTokens: 80))
            }
            rows.append(("Screenshot → answer, end to end", "\(f(e2e)) s", "OCR + tables + Foundation Models, ≤80 tokens, one run"))
        }
        // Embeddings + retrieval accuracy on a small labelled set
        let corpus: [(String, String, String)] = [
            ("lease.txt", "The apartment rental agreement sets monthly rent at 1450 with a two month deposit.", "how much do I pay for housing"),
            ("vaccine.txt", "The dog received its rabies booster at the veterinary clinic in April.", "pet health records"),
            ("flight.txt", "Departure from Mumbai to Tokyo is scheduled for 6 October, seat 14C.", "airplane trip itinerary"),
            ("recipe.txt", "Simmer lentils with turmeric, cumin and garlic for thirty minutes.", "how to cook dal"),
            ("laptop.txt", "The notebook computer warranty covers battery defects for twenty four months.", "guarantee on my computer"),
            ("salary.txt", "Net pay for November was deposited after income tax and pension deductions.", "how much did I earn"),
            ("marathon.txt", "Week nine of the plan has a long run of 28 kilometres on Sunday.", "running training schedule"),
            ("router.txt", "Restart the wireless access point if devices cannot join the home network.", "wifi is not working"),
            ("minutes.txt", "The board agreed to postpone the product launch until the third of March.", "when are we releasing"),
            ("garden.txt", "Tomato seedlings should be moved outdoors after the last frost.", "planting vegetables"),
        ]
        let docs = TempDir()
        for d in corpus { docs.file(d.0, d.1) }
        var providers: [(String, any EmbeddingProvider)] = [("Apple NLEmbedding", AppleNLEmbeddingProvider())]
        if hasDevModel("BAAI_bge-small-en-v1.5") { providers.append(("BGE small en v1.5", MLXEmbeddingProvider(identifier: "bge", directory: devModel("BAAI_bge-small-en-v1.5")))) }
        for (name, e) in providers {
            _ = try await e.embedText(["warm up"])
            let texts = (0..<200).map { "Passage \($0): " + corpus[$0 % 10].1 }
            let secs = try await seconds { _ = try await e.embedText(texts) }
            rows.append(("\(name): embedding throughput", "\(f(200 / secs, 0)) passages/s", "200 short passages, unbatched"))
            let r = try HybridRetriever(path: ":memory:") { e }
            _ = try await r.index(root: docs.url, scope: docs.scope)
            var top1 = 0, top3 = 0
            for d in corpus {
                let hits = try await r.search(d.2, scope: docs.scope, limit: 3).map(\.fileName)
                if hits.first == d.0 { top1 += 1 }
                if hits.contains(d.0) { top3 += 1 }
            }
            rows.append(("\(name): hybrid retrieval accuracy", "top-1 \(top1)/10, top-3 \(top3)/10", "10 documents, 10 paraphrased queries; a smoke test, not a benchmark suite"))
        }
        // Search latency on a larger synthetic collection
        let big = TempDir()
        for i in 0..<1000 { big.file("doc\(i).txt", "Document \(i). " + corpus[i % 10].1 + " Reference number \(i * 7).") }
        let idx = try HybridRetriever(path: t.path + "/bench.sqlite") { AppleNLEmbeddingProvider() }
        var rep = IndexReport()
        let indexTime = try await seconds { rep = try await idx.index(root: big.url, scope: big.scope) }
        rows.append(("Index 1,000 text files", "\(f(indexTime, 1)) s", "\(rep.indexed) files, Apple embedding, cold"))
        let re = try await seconds { _ = try await idx.index(root: big.url, scope: big.scope) }
        rows.append(("Re-index, nothing changed", "\(f(re, 1)) s", "hash check only"))
        var lat: [Double] = []
        for i in 0..<15 { lat.append(try await seconds { _ = try await idx.search(corpus[i % 10].2, scope: big.scope) }) }
        rows.append(("Indexed search latency (median)", "\(f(lat.sorted()[7] * 1000, 0)) ms", "1,000 documents, hybrid, includes permission filtering"))
        // Tool / workflow reliability
        var ok = 0
        let runs = 100
        let wfTime = try await seconds {
            for _ in 0..<runs {
                let w = TempDir(); w.file("invoice_1.pdf"); w.file("lecture_1.txt")
                let h = try Harness(w, decisions: [.allowOnce])
                let r = await WorkflowEngine(executor: h.executor, services: h.services, coordinator: ResourceCoordinator(), gate: PauseGate())
                    .run(WorkflowDefinition.templates[1], inputs: ["folder": .string(w.path)], scope: w.scope)
                if r.error == nil, w.exists("Finance/invoice_1.pdf"), w.exists("Education/lecture_1.txt") { ok += 1 }
            }
        }
        rows.append(("Organizer workflow completion", "\(ok)/\(runs)", "classify → preview → approve → move → verify, \(f(wfTime / Double(runs) * 1000, 0)) ms per run incl. setup"))
        rows.append(("Test process memory after all of the above", ResourceMonitor.memoryLine(), "includes MLX models that were loaded"))

        let out = "# Measured results\n\nGenerated \(Date.now.formatted(date: .abbreviated, time: .shortened)) by `Scripts/benchmark.sh` on \(ProcessInfo.processInfo.operatingSystemVersionString), \(Int(ResourceMonitor.physicalGB)) GB RAM, Debug build. Single machine, single session.\n\n| Measurement | Result | Conditions |\n|---|---|---|\n" + rows.map { "| \($0.0) | \($0.1) | \($0.2) |" }.joined(separator: "\n") + "\n"
        let dest = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Benchmarks/results.md")
        try Data(out.utf8).write(to: dest)
    }
}
