import CoreGraphics
import Foundation

struct ModelCapabilities: Sendable, Equatable {
    var text = true
    var vision = false
    var contextTokens: Int
}

struct GenerationOptions: Sendable {
    var temperature: Double = 0.3
    var topP: Double = 0.95
    var maxTokens: Int = 900
}

struct ChatTurn: Sendable {
    enum Role: String, Sendable { case system, user, assistant }
    var role: Role
    var content: String
}

protocol LanguageModelProvider: Sendable {
    var identifier: String { get }
    func loadModel() async throws
    func unloadModel() async
    func generate(_ turns: [ChatTurn], options: GenerationOptions) async throws -> String
    func stream(_ turns: [ChatTurn], options: GenerationOptions) -> AsyncThrowingStream<String, any Error>
    func cancel() async
    func estimateTokenCount(_ text: String) -> Int
    func capabilities() -> ModelCapabilities
}

extension LanguageModelProvider {
    func estimateTokenCount(_ text: String) -> Int { max(1, text.utf8.count / 3) }
    func generate(_ turns: [ChatTurn], options: GenerationOptions = .init()) async throws -> String {
        var out = ""
        for try await piece in stream(turns, options: options) { out += piece }
        try Task.checkCancellation()
        return out
    }
}

/// CGImage is immutable; this wrapper lets it cross actor boundaries.
struct ImageBox: @unchecked Sendable { let image: CGImage }

protocol VisionLanguageProvider: Sendable {
    func analyzeImage(_ image: ImageBox, prompt: String, options: GenerationOptions) async throws -> String
}

extension VisionLanguageProvider {
    func answerVisualQuestion(_ image: ImageBox, question: String) async throws -> String {
        try await analyzeImage(image, prompt: question, options: .init(maxTokens: 500))
    }
    func describeScreen(_ image: ImageBox) async throws -> String {
        try await analyzeImage(image, prompt: "Describe what is shown in this screenshot.", options: .init(maxTokens: 400))
    }
    func extractStructuredInformation(_ image: ImageBox, fields: [String]) async throws -> String {
        try await analyzeImage(image, prompt: "Extract these fields from the image as `field: value` lines. Write `not visible` when absent. Fields: \(fields.joined(separator: ", "))", options: .init(temperature: 0, maxTokens: 500))
    }
}

protocol EmbeddingProvider: Sendable {
    func embedText(_ texts: [String]) async throws -> [[Float]]
    func embedImage(_ image: ImageBox) async throws -> [Float]
    func vectorDimensions() async throws -> Int
    func modelIdentifier() -> String
}

extension EmbeddingProvider {
    func embedImage(_ image: ImageBox) async throws -> [Float] {
        throw AgentError.unsupported("\(modelIdentifier()) is a text-only embedding model.")
    }
}

protocol SpeechRecognitionProvider: Sendable {
    @MainActor func startRecognition(onUpdate: @escaping @MainActor (String, Float) -> Void, onEnd: @escaping @MainActor () -> Void) async throws
    @MainActor func stopRecognition() -> String
    func transcribeAudio(at url: URL) async throws -> String
}
