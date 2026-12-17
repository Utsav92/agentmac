import Foundation
import FoundationModels

struct AppleFoundationProvider: LanguageModelProvider {
    let identifier = "apple-foundation"

    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(let r): "Apple Intelligence is unavailable on this Mac (\(String(describing: r)))."
        }
    }

    func loadModel() async throws {
        if let r = Self.unavailableReason { throw AgentError.modelUnavailable(r) }
    }
    func unloadModel() async {}
    func cancel() async {}   // cancellation is driven by the consuming Task
    func capabilities() -> ModelCapabilities { .init(contextTokens: SystemLanguageModel.default.contextSize) }

    func stream(_ turns: [ChatTurn], options: GenerationOptions) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await loadModel()
                    let system = turns.filter { $0.role == .system }.map(\.content).joined(separator: "\n")
                    let rest = turns.filter { $0.role != .system }
                    let history = rest.dropLast().map { "\($0.role == .user ? "User" : "Assistant"): \($0.content)" }.joined(separator: "\n")
                    let last = rest.last?.content ?? ""
                    let prompt = history.isEmpty ? last : "Conversation so far:\n\(history)\n\nUser: \(last)"
                    let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
                    let session = system.isEmpty ? LanguageModelSession(model: model) : LanguageModelSession(model: model, instructions: system)
                    let opts = FoundationModels.GenerationOptions(temperature: options.temperature, maximumResponseTokens: options.maxTokens)
                    var emitted = ""
                    for try await snapshot in session.streamResponse(to: prompt, options: opts) {
                        try Task.checkCancellation()
                        let full = snapshot.content
                        if full.hasPrefix(emitted), full.count > emitted.count {
                            continuation.yield(String(full.dropFirst(emitted.count)))
                            emitted = full
                        }
                    }
                    continuation.finish()
                } catch let e as LanguageModelSession.GenerationError {
                    continuation.finish(throwing: AgentError.failed("Apple model: \(e.localizedDescription)"))
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
