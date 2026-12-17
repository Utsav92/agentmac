import Foundation
import Tokenizers
import WhisperKit

/// Local Whisper transcription through WhisperKit, using only files the user downloaded in Models.
actor WhisperTranscriber {
    static let shared = WhisperTranscriber()
    private var kit: WhisperKit?
    private var loadedFrom: URL?

    /// WhisperKit fetches a tokenizer from Hugging Face by itself when it cannot load one locally.
    /// AgentMac never downloads without being asked, so this must pass before WhisperKit is touched.
    static func preflight(_ directory: URL) async throws {
        let fm = FileManager.default
        for name in ["AudioEncoder.mlmodelc", "MelSpectrogram.mlmodelc", "TextDecoder.mlmodelc", "tokenizer.json", "tokenizer_config.json"] {
            guard fm.fileExists(atPath: directory.appending(path: name).path(percentEncoded: false)) else {
                throw AgentError.modelUnavailable("The Whisper model is incomplete (\(name) is missing). Delete it in Models and download it again.")
            }
        }
        do { _ = try await AutoTokenizer.from(modelFolder: directory) }
        catch { throw AgentError.modelUnavailable("The Whisper tokenizer could not be read. Delete the model in Models and download it again.") }
    }

    func transcribe(_ audio: URL, modelDirectory: URL, locale: String) async throws -> String {
        try await Self.preflight(modelDirectory)
        if kit == nil || loadedFrom != modelDirectory {
            let config = WhisperKitConfig(modelFolder: modelDirectory.path(percentEncoded: false), tokenizerFolder: modelDirectory,
                                          verbose: false, logLevel: .error, load: true, download: false)
            kit = try await WhisperKit(config)
            loadedFrom = modelDirectory
        }
        nonisolated(unsafe) let k = kit!
        let options = DecodingOptions(language: String(locale.prefix(2)), skipSpecialTokens: true, withoutTimestamps: true)
        let results = try await k.transcribe(audioPath: audio.path(percentEncoded: false), decodeOptions: options)
        return results.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
