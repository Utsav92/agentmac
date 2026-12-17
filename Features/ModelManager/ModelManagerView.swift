import Observation
import SwiftData
import SwiftUI

@MainActor @Observable
final class ModelsModel {
    var phases: [String: ModelDownloader.Phase] = [:]
    var loaded: Set<String> = []
    var message: String?
    var benchmark: [String: String] = [:]
    let downloader: ModelDownloader
    let router: ModelRouter
    private let context: ModelContext

    init(downloader: ModelDownloader, router: ModelRouter, context: ModelContext) {
        self.downloader = downloader; self.router = router; self.context = context
        for m in ModelCatalog.all where downloader.isInstalled(m) { phases[m.id] = .installed }
        Task {
            await downloader.observe { [weak self] id, phase in
                Task { @MainActor in self?.update(id, phase) }
            }
        }
    }
    func isInstalled(_ m: ModelDescriptor) -> Bool { phases[m.id] == .installed }
    var statusLine: String {
        let id = UserDefaults.standard.string(forKey: SettingKey.languageModel) ?? ""
        if let m = ModelCatalog.find(id), isInstalled(m) { return m.name }
        return AppleFoundationProvider.unavailableReason == nil ? "Apple on-device" : "No model available"
    }
    private func update(_ id: String, _ phase: ModelDownloader.Phase) {
        phases[id] = phase
        if phase == .installed, let m = ModelCatalog.find(id) {
            context.insert(ModelRecord(id: m.id, displayName: m.name, provider: "MLX", path: downloader.directory(m).path(percentEncoded: false), version: m.revision, quantization: m.quantization, capabilities: m.kind.rawValue))
            try? context.save()
        }
    }
    func download(_ m: ModelDescriptor) {
        let d = downloader
        phases[m.id] = .downloading(0)
        Task { await d.start(m) }
    }
    func pause(_ m: ModelDescriptor) { let d = downloader; Task { await d.pause(m) } }
    func delete(_ m: ModelDescriptor) {
        Task {
            await router.unload(id: m.id)
            do { try await downloader.delete(m); phases[m.id] = nil; loaded.remove(m.id) } catch { message = error.localizedDescription }
            let id = m.id
            try? context.delete(model: ModelRecord.self, where: #Predicate { $0.id == id })
        }
    }
    func verify(_ m: ModelDescriptor) {
        Task {
            message = "Verifying \(m.name)…"
            do { message = try await downloader.verifyInstalled(m) ? "\(m.name): every file matches the published checksums." : "\(m.name): a file does not match. Delete it and download again." }
            catch { message = error.localizedDescription }
        }
    }
    func load(_ m: ModelDescriptor) {
        Task {
            do { try await router.load(id: m.id); loaded.insert(m.id) } catch { message = error.localizedDescription }
        }
    }
    func unload(_ m: ModelDescriptor) { Task { await router.unload(id: m.id); loaded.remove(m.id) } }
    func runBenchmark(id: String) {
        Task {
            benchmark[id] = "Running…"
            do {
                let start = ContinuousClock.now
                let p = try await router.provider(id: id)
                try await p.loadModel()
                let loadTime = (ContinuousClock.now - start) / .seconds(1)
                let t0 = ContinuousClock.now
                var first: Double?, out = ""
                for try await piece in p.stream([.init(role: .user, content: "Write four sentences about why the sky is blue.")], options: .init(temperature: 0, maxTokens: 160)) {
                    if first == nil { first = (ContinuousClock.now - t0) / .seconds(1) }
                    out += piece
                }
                let total = (ContinuousClock.now - t0) / .seconds(1)
                benchmark[id] = String(format: "load %.2f s · first token %.2f s · ~%.0f tok/s (estimated from text length)", loadTime, first ?? 0, Double(p.estimateTokenCount(out)) / max(0.01, total - (first ?? 0)))
            } catch { benchmark[id] = error.localizedDescription }
        }
    }
}

struct ModelStatusCard: View {
    let m: ModelDescriptor
    @Bindable var model: ModelsModel
    @AppStorage(SettingKey.languageModel) private var language = "apple-foundation"
    @AppStorage(SettingKey.visionModel) private var vision = ""
    @AppStorage(SettingKey.embeddingModel) private var embedding = "apple-nl"
    @AppStorage(SettingKey.speechEngine) private var speech = "apple"
    @AppStorage(SettingKey.memoryBudgetGB) private var budget = 8.0
    @State private var confirmDownload = false

    var isDefault: Bool {
        switch m.kind {
        case .language: language == m.id
        case .vision: vision == m.id
        case .embedding: embedding == m.id
        case .speech: speech == m.id
        }
    }
    var body: some View {
        let phase = model.phases[m.id] ?? .idle
        let verdict = ModelRecommender.assess(m, physicalGB: ResourceMonitor.physicalGB, budgetGB: budget, freeDiskGB: ResourceMonitor.freeDiskGB(), underPressure: false, installed: phase == .installed)
        GlassPanel {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(m.name).font(.headline)
                    if isDefault { Text("Default").font(.caption2.bold()).foregroundStyle(Theme.accent) }
                    Spacer()
                    Text(m.kind.rawValue.capitalized).font(.caption).foregroundStyle(.secondary)
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                    GridRow { Text("Provider"); Text("\(m.kind == .speech ? "WhisperKit" : "MLX") · \(m.family)") }
                    GridRow { Text("Parameters"); Text("\(m.parameters) · \(m.quantization)") }
                    GridRow { Text("Download"); Text("\(m.downloadMB) MB · ~\(String(format: "%.1f", m.runtimeGB)) GB in memory") }
                    GridRow { Text("Context"); Text("\(m.contextLength.formatted()) tokens") }
                    GridRow { Text("License"); Text(m.license) }
                    GridRow { Text("This Mac"); Text(verdict.reason).foregroundStyle(verdict.ok ? Theme.success : Theme.warning) }
                    GridRow { Text("Tested"); Text(m.verified ? "Run end to end during development" : "Listed for compatibility; not run by the developers") }
                }.font(.caption)
                switch phase {
                case .idle, .failed:
                    if case .failed(let e) = phase { Text(e).font(.caption).foregroundStyle(Theme.destructive) }
                    Button("Download…", systemImage: "arrow.down.circle") { confirmDownload = true }
                case .downloading(let p):
                    HStack { ProgressView(value: p); Text(p, format: .percent.precision(.fractionLength(0))).monospacedDigit(); Button("Pause") { model.pause(m) } }
                case .paused(let p):
                    HStack { ProgressView(value: p); Button("Resume") { model.download(m) }; Button("Delete") { model.delete(m) } }
                case .verifying: ProgressView("Verifying checksums…").controlSize(.small)
                case .installed:
                    HStack {
                        if model.loaded.contains(m.id) { Button("Unload") { model.unload(m) } } else if m.kind == .language || m.kind == .vision { Button("Load") { model.load(m) } }
                        Button(isDefault ? "Is Default" : "Set as Default") {
                            switch m.kind {
                            case .language: language = m.id
                            case .vision: vision = m.id
                            case .embedding: embedding = m.id
                            case .speech: speech = m.id
                            }
                        }.disabled(isDefault)
                        Menu("More") {
                            Button("Verify Checksums") { model.verify(m) }
                            if m.kind == .language { Button("Run Benchmark") { model.runBenchmark(id: m.id) } }
                            Button("Delete Model", role: .destructive) { model.delete(m) }
                        }.fixedSize()
                    }.controlSize(.small)
                }
                if let b = model.benchmark[m.id] { Text(b).font(.caption.monospaced()) }
            }
        }
        .confirmationDialog("Download \(m.name)?", isPresented: $confirmDownload) {
            Button("Download \(m.downloadMB) MB from huggingface.co") { model.download(m) }
        } message: { Text("Source: \(m.repo) at commit \(m.revision.prefix(12))\(m.companion.map { ", plus its tokenizer from \($0.repo)" } ?? ""). License: \(m.license). Every file is checked against the published checksum before use.") }
    }
}

struct ModelManagerView: View {
    @Bindable var model: ModelsModel
    @AppStorage(SettingKey.languageModel) private var language = "apple-foundation"
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let m = model.message { ErrorBanner(message: m) { model.message = nil } }
                GlassPanel {
                    HStack {
                        Image(systemName: "apple.logo").font(.title)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Apple Foundation Model").font(.headline)
                            Text(AppleFoundationProvider.unavailableReason ?? "Available on this Mac. Built into macOS, text only, no download.").font(.caption).foregroundStyle(.secondary)
                            if let b = model.benchmark["apple-foundation"] { Text(b).font(.caption.monospaced()) }
                        }
                        Spacer()
                        Button("Benchmark") { model.runBenchmark(id: "apple-foundation") }
                        Button(language == "apple-foundation" ? "Is Default" : "Set as Default") { language = "apple-foundation" }.disabled(language == "apple-foundation")
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 14, alignment: .top)], spacing: 14) {
                    ForEach(ModelCatalog.all) { ModelStatusCard(m: $0, model: model) }
                }
            }.padding()
        }
        .navigationTitle("Models")
    }
}
