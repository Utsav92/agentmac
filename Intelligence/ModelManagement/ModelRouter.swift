import Foundation

struct InferenceMetrics: Sendable {
    var model: String
    var firstTokenSeconds: Double
    var tokensPerSecond: Double
    var outputTokens: Int
}

/// Owns the active providers, serialises inference, and unloads idle MLX models.
actor ModelRouter {
    private let downloader: ModelDownloader
    private let extraModelDirs: [String: URL]
    private var mlx: [String: MLXProvider] = [:]
    private var embedders: [String: any EmbeddingProvider] = [:]
    private var lastUse: [String: Date] = [:]
    private var inFlight = 0
    private(set) var lastMetrics: InferenceMetrics?
    private var pressure: (any DispatchSourceMemoryPressure)?

    init(downloader: ModelDownloader, extraModelDirs: [String: URL] = [:]) {
        self.downloader = downloader; self.extraModelDirs = extraModelDirs
    }

    func startMonitoring() {
        guard pressure == nil else { return }
        let src = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global())
        src.setEventHandler { [weak self] in Task { await self?.unloadAll() } }
        src.resume(); pressure = src
        Task { [weak self] in
            while let self {
                try? await Task.sleep(for: .seconds(30))
                await self.unloadIdle()
            }
        }
    }

    func directory(_ m: ModelDescriptor) -> URL? {
        if let d = extraModelDirs[m.id] { return d }
        return downloader.isInstalled(m) ? downloader.directory(m) : nil
    }

    func provider(id: String) throws -> any LanguageModelProvider {
        if id == "apple-foundation" || id.isEmpty { return AppleFoundationProvider() }
        return try mlxProvider(id: id)
    }

    private func mlxProvider(id: String) throws -> MLXProvider {
        guard let m = ModelCatalog.find(id), m.kind == .language || m.kind == .vision else { throw AgentError.modelUnavailable("Unknown model “\(id)”.") }
        guard let dir = directory(m) else { throw AgentError.modelUnavailable("\(m.name) is not installed. Download it in Models.") }
        lastUse[id] = .now
        if let p = mlx[id] { return p }
        let p = MLXProvider(identifier: id, directory: dir, isVision: m.kind == .vision, contextTokens: m.contextLength)
        mlx[id] = p
        return p
    }

    /// The configured language model, falling back to any other usable local model.
    func language() throws -> any LanguageModelProvider {
        let id = UserDefaults.standard.string(forKey: SettingKey.languageModel) ?? "apple-foundation"
        if id != "apple-foundation", let p = try? provider(id: id) { return p }
        if AppleFoundationProvider.unavailableReason == nil { return AppleFoundationProvider() }
        for m in ModelCatalog.all where m.kind == .language && directory(m) != nil { return try provider(id: m.id) }
        throw AgentError.modelUnavailable("No language model is available. Enable Apple Intelligence or download a model in Models.")
    }

    func vision() -> (any VisionLanguageProvider)? {
        let chosen = UserDefaults.standard.string(forKey: SettingKey.visionModel) ?? ""
        let ids = [chosen] + ModelCatalog.all.filter { $0.kind == .vision }.map(\.id)
        for id in ids where !id.isEmpty { if let p = try? mlxProvider(id: id), p.isVision { return p } }
        return nil
    }

    func embedder() -> any EmbeddingProvider {
        let id = UserDefaults.standard.string(forKey: SettingKey.embeddingModel) ?? "apple-nl"
        if let e = embedders[id] { return e }
        if let m = ModelCatalog.find(id), m.kind == .embedding, let dir = directory(m) {
            let e = MLXEmbeddingProvider(identifier: "\(m.id)@\(m.revision.prefix(8))", directory: dir)
            embedders[id] = e; return e
        }
        if let e = embedders["apple-nl"] { return e }
        let e = AppleNLEmbeddingProvider(); embedders["apple-nl"] = e; return e
    }

    func complete(_ turns: [ChatTurn], options: GenerationOptions? = nil, onToken: (@Sendable (String) async -> Void)? = nil) async throws -> String {
        while inFlight > 0 { try await Task.sleep(for: .milliseconds(40)) }   // one generation at a time
        inFlight += 1
        defer { inFlight -= 1 }
        let p = try language()
        let opts = options ?? Self.userOptions()
        let start = ContinuousClock.now
        var first: Duration?
        var out = ""
        let interval = Log.signposter.beginInterval("generate")
        defer { Log.signposter.endInterval("generate", interval) }
        for try await piece in p.stream(turns, options: opts) {
            try Task.checkCancellation()
            if first == nil { first = ContinuousClock.now - start }
            out += piece
            await onToken?(piece)
        }
        try Task.checkCancellation()
        let total = (ContinuousClock.now - start) / .seconds(1)
        let ttft = (first ?? .zero) / .seconds(1)
        let tokens = p.estimateTokenCount(out)
        lastMetrics = .init(model: p.identifier, firstTokenSeconds: ttft, tokensPerSecond: Double(tokens) / max(0.001, total - ttft), outputTokens: tokens)
        return out
    }

    static func userOptions() -> GenerationOptions {
        let d = UserDefaults.standard
        return .init(temperature: d.double(forKey: SettingKey.temperature), topP: d.double(forKey: SettingKey.topP), maxTokens: max(64, d.integer(forKey: SettingKey.maxTokens)))
    }

    /// Characters of source material that safely fit beside instructions and the answer.
    func contextBudgetChars() -> Int {
        let tokens = (try? language().capabilities().contextTokens) ?? 4096
        let cap = UserDefaults.standard.integer(forKey: SettingKey.contextSize)
        let usable = min(tokens, cap > 0 ? cap : tokens) - 1600
        return max(2400, usable * 3)
    }

    func load(id: String) async throws { try await provider(id: id).loadModel() }
    func unload(id: String) async { await mlx[id]?.unloadModel(); mlx[id] = nil; embedders[id] = nil }
    func unloadAll() async {
        for p in mlx.values { await p.unloadModel() }
        mlx.removeAll(); embedders.removeAll()
    }
    private func unloadIdle() async {
        let mins = UserDefaults.standard.integer(forKey: SettingKey.autoUnloadMinutes)
        guard mins > 0, inFlight == 0 else { return }
        for (id, p) in mlx where (lastUse[id] ?? .distantPast) < Date.now.addingTimeInterval(-Double(mins) * 60) {
            await p.unloadModel(); mlx[id] = nil
        }
    }
    func loadedModels() async -> [String] {
        var out: [String] = []
        for (id, p) in mlx where await p.isLoaded { out.append(id) }
        return out
    }
}
