import Foundation
import MLX
import MLXEmbedders
import NaturalLanguage

/// Built into macOS: no download. English sentence embedding, 512 dimensions.
actor AppleNLEmbeddingProvider: EmbeddingProvider {
    private lazy var model = NLEmbedding.sentenceEmbedding(for: .english)
    nonisolated func modelIdentifier() -> String { "apple-nl-sentence-en-v1" }
    func vectorDimensions() async throws -> Int {
        guard let model else { throw AgentError.modelUnavailable("The system sentence embedding is not available.") }
        return model.dimension
    }
    func embedText(_ texts: [String]) async throws -> [[Float]] {
        guard let model else { throw AgentError.modelUnavailable("The system sentence embedding is not available.") }
        return try texts.map { t in
            try Task.checkCancellation()
            return (model.vector(for: String(t.prefix(2000))) ?? [Double](repeating: 0, count: model.dimension)).map(Float.init)
        }
    }
}

actor MLXEmbeddingProvider: EmbeddingProvider {
    private let id: String
    private let directory: URL
    private var container: MLXEmbedders.ModelContainer?
    init(identifier: String, directory: URL) { id = identifier; self.directory = directory }
    nonisolated func modelIdentifier() -> String { id }
    func vectorDimensions() async throws -> Int { try await embedText(["dimension probe"])[0].count }

    func embedText(_ texts: [String]) async throws -> [[Float]] {
        if container == nil {
            container = try await MLXEmbedders.loadModelContainer(configuration: .init(directory: directory))
        }
        var out: [[Float]] = []
        for t in texts {
            try Task.checkCancellation()
            let v = await container!.perform { model, tokenizer, pooler -> [Float] in
                var ids = tokenizer.encode(text: t)
                if ids.count > 512 { ids = Array(ids.prefix(511)) + [ids[ids.count - 1]] }
                let x = MLXArray(ids).reshaped(1, -1)
                let r = pooler(model(x, positionIds: nil, tokenTypeIds: MLXArray.zeros(like: x), attentionMask: MLXArray.ones(like: x)), normalize: true)
                r.eval()
                return r.asArray(Float.self)
            }
            out.append(v)
        }
        return out
    }
}
