import CoreImage
import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import MLXVLM

/// Removes <think>…</think> spans from a token stream, including tags split across chunks.
struct ThinkFilter {
    private var buffer = ""
    private var inside = false
    mutating func feed(_ chunk: String) -> String {
        buffer += chunk
        var out = ""
        while true {
            let tag = inside ? "</think>" : "<think>"
            if let r = buffer.range(of: tag) {
                if !inside { out += buffer[..<r.lowerBound] }
                buffer = String(buffer[r.upperBound...])
                inside.toggle()
                continue
            }
            var keep = 0
            for n in stride(from: min(tag.count - 1, buffer.count), to: 0, by: -1) where tag.hasPrefix(buffer.suffix(n)) { keep = n; break }
            if !inside { out += buffer.dropLast(keep) }
            buffer = String(buffer.suffix(keep))
            return out
        }
    }
    mutating func finish() -> String { defer { buffer = "" }; return inside ? "" : buffer }
}

/// One MLX model (text or vision-language) loaded from a verified local directory.
actor MLXProvider: LanguageModelProvider, VisionLanguageProvider {
    nonisolated let identifier: String
    nonisolated let isVision: Bool
    nonisolated let contextTokens: Int
    private let directory: URL
    private var container: ModelContainer?
    private var loading: Task<ModelContainer, any Error>?
    private var active: [UUID: Task<Void, Never>] = [:]

    init(identifier: String, directory: URL, isVision: Bool, contextTokens: Int) {
        self.identifier = identifier; self.directory = directory; self.isVision = isVision; self.contextTokens = contextTokens
    }

    nonisolated func capabilities() -> ModelCapabilities { .init(vision: isVision, contextTokens: contextTokens) }

    private func loaded() async throws -> ModelContainer {
        if let container { return container }
        if let loading { return try await loading.value }
        let dir = directory, vision = isVision
        let t = Task<ModelContainer, any Error> {
            MLX.GPU.set(cacheLimit: 256 << 20)
            let cfg = ModelConfiguration(directory: dir)
            return vision ? try await VLMModelFactory.shared.loadContainer(configuration: cfg)
                          : try await LLMModelFactory.shared.loadContainer(configuration: cfg)
        }
        loading = t
        defer { loading = nil }
        let c = try await t.value
        container = c
        return c
    }

    func loadModel() async throws { _ = try await loaded() }
    var isLoaded: Bool { container != nil }
    func unloadModel() async {
        cancelAll()
        container = nil
        MLX.GPU.clearCache()
    }
    func cancel() async { cancelAll() }
    private func cancelAll() { active.values.forEach { $0.cancel() }; active.removeAll() }

    nonisolated func stream(_ turns: [ChatTurn], options: GenerationOptions) -> AsyncThrowingStream<String, any Error> {
        run(turns, image: nil, options: options)
    }

    func analyzeImage(_ image: ImageBox, prompt: String, options: GenerationOptions) async throws -> String {
        guard isVision else { throw AgentError.unsupported("\(identifier) cannot read images.") }
        var out = ""
        for try await s in run([.init(role: .user, content: prompt)], image: image, options: options) { out += s }
        try Task.checkCancellation()
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private func run(_ turns: [ChatTurn], image: ImageBox?, options: GenerationOptions) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let id = UUID()
            let task = Task { await self.generateLoop(id, turns, image, options, continuation) }
            continuation.onTermination = { _ in task.cancel() }
            Task { await self.track(id, task) }
        }
    }
    private func track(_ id: UUID, _ task: Task<Void, Never>) { active[id] = task }

    private func generateLoop(_ id: UUID, _ turns: [ChatTurn], _ image: ImageBox?, _ options: GenerationOptions,
                              _ continuation: AsyncThrowingStream<String, any Error>.Continuation) async {
        defer { active[id] = nil }
        do {
            let c = try await loaded()
            let vision = isVision
            try await c.perform { ctx in
                let messages: [Chat.Message] = turns.enumerated().map { i, t in
                    switch t.role {
                    case .system: .system(t.content)
                    case .assistant: .assistant(t.content)
                    case .user:
                        if let image, i == turns.count - 1 { .user(t.content, images: [.ciImage(CIImage(cgImage: image.image))]) } else { .user(t.content) }
                    }
                }
                let user = UserInput(chat: messages, additionalContext: vision ? nil : ["enable_thinking": false])
                let input = try await ctx.processor.prepare(input: user)
                let params = GenerateParameters(maxTokens: options.maxTokens, temperature: Float(options.temperature), topP: Float(options.topP),
                                               // mlx-swift-lm 2.31.3 crashes (broadcast_shapes) if a repetition penalty is applied to a prompt with image tokens.
                                               repetitionPenalty: image == nil ? 1.05 : nil)
                var filter = ThinkFilter()
                for await g in try MLXLMCommon.generate(input: input, parameters: params, context: ctx) {
                    if Task.isCancelled { break }
                    if let text = g.chunk {
                        let visible = filter.feed(text)
                        if !visible.isEmpty { continuation.yield(visible) }
                    }
                }
                let tail = filter.finish()
                if !tail.isEmpty { continuation.yield(tail) }
            }
            continuation.finish(throwing: Task.isCancelled ? CancellationError() : nil)
        } catch { continuation.finish(throwing: error) }
    }
}
