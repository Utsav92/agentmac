import Foundation
import Testing
@testable import AgentMac

private var runCatalog: Bool { ProcessInfo.processInfo.environment["AGENTMAC_ALL_MODELS"] == "1" }

/// Downloads each larger catalog model through the app's downloader (~9.3 GB total), loads it and checks a real answer.
/// Opt-in: TEST_RUNNER_AGENTMAC_ALL_MODELS=1 Scripts/test.sh
@Suite(.serialized, .enabled(if: runCatalog)) struct CatalogModelTests {
    @Test(arguments: ["qwen2.5-1.5b", "qwen3-4b", "gemma3-4b", "qwen2.5-vl-3b"]) func downloadLoadAnswer(_ id: String) async throws {
        let m = try #require(ModelCatalog.find(id))
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: ".build/models-app", directoryHint: .isDirectory)
        let d = ModelDownloader(root: root)
        await d.start(m)
        for _ in 0..<1800 where !d.isInstalled(m) { try await Task.sleep(for: .seconds(1)) }
        try #require(d.isInstalled(m), "download did not finish")
        let vision = m.kind == .vision
        let p = MLXProvider(identifier: id, directory: d.directory(m), isVision: vision, contextTokens: m.contextLength)
        var start = ContinuousClock.now
        try await p.loadModel()
        let load = (ContinuousClock.now - start) / .seconds(1)
        start = .now
        var answer = ""
        let options = GenerationOptions(temperature: 0, maxTokens: 60)
        if vision {
            let photo = t.url.appending(path: "photo.heic")
            try Data(contentsOf: URL(filePath: "/Library/User Pictures/Animals/Zebra.heic").resolvingSymlinksInPath()).write(to: photo)
            answer = try await p.analyzeImage(OCREngine.load(photo, maxSide: 512), prompt: "What animal is in this picture? Answer in one short sentence.", options: options)
        } else {
            for try await piece in p.stream([.init(role: .user, content: "What is the capital of Japan? Answer in one short sentence.")], options: options) { answer += piece }
        }
        let secs = (ContinuousClock.now - start) / .seconds(1)
        print("MODELRESULT \(id) | load \(String(format: "%.1f", load)) s | answer \(String(format: "%.1f", secs)) s | \(answer.replacingOccurrences(of: "\n", with: " "))")
        #expect(answer.localizedCaseInsensitiveContains(vision ? "zebra" : "Tokyo"), "\(answer)")
        await p.unloadModel()
    }
    let t = TempDir()
}
