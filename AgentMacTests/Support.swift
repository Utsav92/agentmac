import AppKit
import Foundation
import Testing
@testable import AgentMac

/// A throwaway directory. Every destructive test runs inside one of these.
final class TempDir: Sendable {
    let url: URL
    init() {
        let base = FileManager.default.temporaryDirectory.appending(path: "agentmac-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try! FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        url = URL(filePath: ResourceScope.canonical(base.path(percentEncoded: false))!, directoryHint: .isDirectory)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    var path: String { String(url.path(percentEncoded: false).dropLast()) }
    var scope: ResourceScope { .init(readRoots: [path], writeRoots: [path]) }
    @discardableResult func file(_ name: String, _ text: String = "content") -> URL {
        let u = url.appending(path: name)
        try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data(text.utf8).write(to: u)
        return u
    }
    func exists(_ name: String) -> Bool { SafeFS.exists(url.appending(path: name)) }
    @discardableResult func pdf(_ name: String, pages: [String]) -> URL {
        let u = url.appending(path: name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = CGContext(u as CFURL, mediaBox: &box, nil)!
        for text in pages {
            ctx.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            (text as NSString).draw(in: box.insetBy(dx: 50, dy: 50), withAttributes: [.font: NSFont.systemFont(ofSize: 14)])
            NSGraphicsContext.restoreGraphicsState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return u
    }
}

func renderText(_ lines: [String]) -> ImageBox {
    let w = 1000, h = 120 * lines.count + 80
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    for (i, l) in lines.enumerated() {
        (l as NSString).draw(at: NSPoint(x: 40, y: h - 120 * (i + 1)), withAttributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
    }
    NSGraphicsContext.restoreGraphicsState()
    return ImageBox(image: ctx.makeImage()!)
}

struct FakeEmbedder: EmbeddingProvider {
    var id = "fake-v1"
    func modelIdentifier() -> String { id }
    func vectorDimensions() async throws -> Int { 8 }
    func embedText(_ texts: [String]) async throws -> [[Float]] {
        texts.map { t in
            var v = [Float](repeating: 0, count: 8)
            for (i, b) in t.lowercased().utf8.enumerated() { v[Int(b) % 8] += 1 + Float(i % 3) * 0.01 }
            return v
        }
    }
}

/// Test double for the approval dialog. Records every request it is shown.
actor ScriptedPresenter: ApprovalPresenting {
    private var script: [ApprovalDecision]
    private(set) var requests: [ApprovalRequest] = []
    private let before: @Sendable () -> Void
    init(_ script: [ApprovalDecision], before: @escaping @Sendable () -> Void = {}) { self.script = script; self.before = before }
    func decide(_ request: ApprovalRequest) async -> ApprovalDecision {
        requests.append(request)
        before()
        return script.isEmpty ? .reject : script.removeFirst()
    }
}

struct FakeAX: AccessibilityControlling {
    func snapshot(bundleID: String) async throws -> AXSnapshot { .init(bundleID: bundleID, appName: "Fake", windowTitle: "W", nodes: [], truncated: false) }
    func press(bundleID: String, role: String, title: String) async throws -> (before: String, after: String) { ("a", "a") }
    func setText(bundleID: String, role: String, title: String, text: String) async throws -> String { text }
}

struct Harness {
    let store: Store
    let services: ToolServices
    let presenter: ScriptedPresenter

    init(_ tmp: TempDir, decisions: [ApprovalDecision] = [], before: @escaping @Sendable () -> Void = {}) throws {
        store = Store(modelContainer: try Store.container(url: nil))
        let router = ModelRouter(downloader: ModelDownloader(root: tmp.url.appending(path: ".models")))
        let retriever = try HybridRetriever(path: ":memory:") { FakeEmbedder() }
        let trashDir = tmp.url.appending(path: ".trash")
        services = ToolServices(store: store, router: router, retriever: retriever, accessibility: FakeAX(), apps: WorkspaceController(), screen: ScreenSelectionStore(),
            planner: { _, _ in AgentPlan(goal: "", steps: []) }, cancelTask: {},
            trash: { u in
                try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
                let d = trashDir.appending(path: u.lastPathComponent)
                try FileManager.default.moveItem(at: u, to: d)
                return d
            })
        presenter = ScriptedPresenter(decisions, before: before)
    }
    var executor: ToolExecutor { ToolExecutor(registry: .standard, approvals: ApprovalManager(), presenter: presenter, disabledTools: { [] }) }
    var engine: ExecutionEngine { ExecutionEngine(executor: executor, services: services, coordinator: ResourceCoordinator(), gate: PauseGate()) }
    func run(_ tool: String, _ args: ToolArguments, scope: ResourceScope, task: UUID = UUID()) async throws -> StepResult {
        try await executor.run(toolID: tool, arguments: args, timeout: 30, context: ToolContext(taskID: task, scope: scope, services: services))
    }
}

func p(_ u: URL) -> JSONValue { .string(u.path(percentEncoded: false)) }
