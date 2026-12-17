import Foundation

struct ModelDescriptor: Identifiable, Sendable, Hashable {
    enum Kind: String, Sendable { case language, vision, embedding, speech }
    /// Files taken from a second repository, also pinned (Whisper's tokenizer lives apart from its Core ML weights).
    struct Companion: Sendable, Hashable { var repo: String; var revision: String; var files: [String] }
    var id: String
    var name: String
    var family: String
    var kind: Kind
    var repo: String
    var revision: String
    var parameters: String
    var quantization: String
    var downloadMB: Int
    var runtimeGB: Double
    var contextLength: Int
    var license: String
    /// True only for models that were downloaded and run end to end while building this app.
    var verified: Bool
    /// Only this folder of the repository is downloaded; its contents become the model directory.
    var subdirectory: String? = nil
    var companion: Companion? = nil
}

enum ModelCatalog {
    static let all: [ModelDescriptor] = [
        .init(id: "qwen3-0.6b", name: "Qwen3 0.6B", family: "Qwen3", kind: .language, repo: "mlx-community/Qwen3-0.6B-4bit", revision: "73e3e38d981303bc594367cd910ea6eb48349da8", parameters: "0.6B", quantization: "4-bit", downloadMB: 351, runtimeGB: 0.7, contextLength: 32768, license: "Apache-2.0", verified: true),
        .init(id: "qwen2.5-1.5b", name: "Qwen2.5 1.5B Instruct", family: "Qwen2.5", kind: .language, repo: "mlx-community/Qwen2.5-1.5B-Instruct-4bit", revision: "8b403126fc14f14cfc99bb4cfa72ecbc129ea677", parameters: "1.5B", quantization: "4-bit", downloadMB: 880, runtimeGB: 1.4, contextLength: 32768, license: "Apache-2.0", verified: false),
        .init(id: "qwen3-4b", name: "Qwen3 4B", family: "Qwen3", kind: .language, repo: "mlx-community/Qwen3-4B-4bit", revision: "4dcb3d101c2a062e5c1d4bb173588c54ea6c4d25", parameters: "4B", quantization: "4-bit", downloadMB: 2279, runtimeGB: 3.2, contextLength: 32768, license: "Apache-2.0", verified: false),
        .init(id: "smolvlm2-500m", name: "SmolVLM2 500M", family: "SmolVLM2", kind: .vision, repo: "mlx-community/SmolVLM2-500M-Video-Instruct-mlx", revision: "fa57db46815177fbdfd65cc85a2b3416a8332268", parameters: "0.5B", quantization: "bf16", downloadMB: 1020, runtimeGB: 1.6, contextLength: 8192, license: "Apache-2.0", verified: true),
        .init(id: "qwen2.5-vl-3b", name: "Qwen2.5-VL 3B Instruct", family: "Qwen2.5-VL", kind: .vision, repo: "mlx-community/Qwen2.5-VL-3B-Instruct-4bit", revision: "46d4cf06a06ffc1a766c214174f9cbed2f45bcab", parameters: "3B", quantization: "4-bit", downloadMB: 3090, runtimeGB: 4.5, contextLength: 32768, license: "Qwen Research License (non-commercial)", verified: false),
        .init(id: "gemma3-4b", name: "Gemma 3 4B IT (QAT)", family: "Gemma 3", kind: .vision, repo: "mlx-community/gemma-3-4b-it-qat-4bit", revision: "3d9ef289111449933c22761961f16a5df237ce2a", parameters: "4B", quantization: "4-bit QAT", downloadMB: 3035, runtimeGB: 4.2, contextLength: 8192, license: "Gemma Terms of Use (check before use)", verified: false),
        .init(id: "bge-small-en", name: "BGE Small EN v1.5", family: "BGE", kind: .embedding, repo: "BAAI/bge-small-en-v1.5", revision: "5c38ec7c405ec4b44b94cc5a9bb96e735b38267a", parameters: "33M", quantization: "fp32", downloadMB: 135, runtimeGB: 0.3, contextLength: 512, license: "MIT", verified: true),
        .init(id: "whisper-base", name: "Whisper Base", family: "Whisper", kind: .speech, repo: "argmaxinc/whisperkit-coreml", revision: "0f63a7800b00dd0226abd051b906c246e1907482", parameters: "74M", quantization: "Core ML", downloadMB: 150, runtimeGB: 0.4, contextLength: 448, license: "MIT (weights), Apache-2.0 (tokenizer)", verified: false,
              subdirectory: "openai_whisper-base", companion: .init(repo: "openai/whisper-base", revision: "e37978b90ca9030d5170a5c07aadb050351a65bb", files: ["tokenizer.json", "tokenizer_config.json"])),
    ]
    static func find(_ id: String) -> ModelDescriptor? { all.first { $0.id == id } }
}

enum ModelRecommender {
    struct Verdict: Sendable { var ok: Bool; var reason: String }
    static func assess(_ m: ModelDescriptor, physicalGB: Double, budgetGB: Double, freeDiskGB: Double, underPressure: Bool, installed: Bool) -> Verdict {
        if !installed, freeDiskGB < Double(m.downloadMB) / 1000 + 2 { return .init(ok: false, reason: "Not enough free storage") }
        if m.runtimeGB > physicalGB * 0.6 { return .init(ok: false, reason: "Too large for \(Int(physicalGB)) GB of memory") }
        if m.runtimeGB > budgetGB { return .init(ok: false, reason: "Exceeds your \(Int(budgetGB)) GB model budget") }
        if underPressure, m.runtimeGB > 2 { return .init(ok: false, reason: "Memory pressure is high right now") }
        return .init(ok: true, reason: "Fits this Mac")
    }
    static func best(kind: ModelDescriptor.Kind, physicalGB: Double, budgetGB: Double, freeDiskGB: Double, underPressure: Bool) -> ModelDescriptor? {
        ModelCatalog.all.filter { $0.kind == kind && assess($0, physicalGB: physicalGB, budgetGB: budgetGB, freeDiskGB: freeDiskGB, underPressure: underPressure, installed: false).ok }
            .max { ($0.verified ? 1 : 0, $0.runtimeGB) < ($1.verified ? 1 : 0, $1.runtimeGB) }
    }
}
