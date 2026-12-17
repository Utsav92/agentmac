import Foundation
import Testing
@testable import AgentMac

private let model = ModelCatalog.find("whisper-base")!
private var liveTests: Bool { ProcessInfo.processInfo.environment["AGENTMAC_WHISPER"] == "1" }

@Suite struct WhisperTests {
    @Test(arguments: ["config.json", "TextDecoder.mlmodelc/weights/weight.bin", "AudioEncoder.mlmodelc/model.mil", "MelSpectrogram.mlmodelc/analytics/coremldata.bin"])
    func acceptsModelData(_ path: String) { #expect(ModelDownloader.isSafeCoreML(path: path)) }

    @Test(arguments: ["../evil.json", "/etc/x.json", "run.py", "weights.bin", "TextDecoder.mlmodelc/../../x.bin", "TextDecoder.mlmodelc/post.sh", "TextDecoder.mlmodelc/.hidden.bin", "other/weight.bin", "TextDecoder.mlmodelc//x.bin"])
    func rejectsEverythingElse(_ path: String) { #expect(!ModelDownloader.isSafeCoreML(path: path)) }

    @Test func missingTokenizerIsRefusedBeforeWhisperKitCanDownloadOne() async {
        let t = TempDir()
        for d in ["AudioEncoder.mlmodelc", "MelSpectrogram.mlmodelc", "TextDecoder.mlmodelc"] { t.file(d + "/model.mil") }
        await #expect(throws: AgentError.self) { try await WhisperTranscriber.preflight(t.url) }
    }
    @Test func corruptTokenizerIsRefused() async {
        let t = TempDir()
        for d in ["AudioEncoder.mlmodelc", "MelSpectrogram.mlmodelc", "TextDecoder.mlmodelc"] { t.file(d + "/model.mil") }
        t.file("tokenizer.json", "not json"); t.file("tokenizer_config.json", "not json")
        await #expect(throws: AgentError.self) { try await WhisperTranscriber.preflight(t.url) }
    }

    /// End to end: download through the app, synthesize speech with `say`, transcribe it. Needs ~150 MB.
    /// Opt-in: TEST_RUNNER_AGENTMAC_WHISPER=1 Scripts/test.sh
    @Test(.enabled(if: liveTests)) func downloadAndTranscribe() async throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: ".build/models-app", directoryHint: .isDirectory)
        let d = ModelDownloader(root: root)
        await d.start(model)
        for _ in 0..<300 where !d.isInstalled(model) { try await Task.sleep(for: .seconds(1)) }
        try #require(d.isInstalled(model))
        let t = TempDir(), audio = t.url.appending(path: "speech.aiff")
        let say = Process()
        say.executableURL = URL(filePath: "/usr/bin/say")
        say.arguments = ["-o", audio.path(percentEncoded: false), "Please organize the invoices in my downloads folder."]
        try say.run(); say.waitUntilExit()
        let text = try await WhisperTranscriber.shared.transcribe(audio, modelDirectory: d.directory(model), locale: "en-US").lowercased()
        #expect(text.contains("invoices") && text.contains("downloads"), "\(text)")
    }
}
