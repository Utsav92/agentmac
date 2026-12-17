import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class ScreenModel {
    private(set) var image: ImageBox?
    private(set) var label = ""
    private(set) var ocr: OCRResult?
    var text = ""
    var region: CGRect?
    var busy = false
    var error: String?
    var answerText: String?
    private let router: ModelRouter
    private let selection: ScreenSelectionStore
    private let capturer = ScreenCaptureService()
    var capturing = false
    private var work: Task<Void, Never>?

    init(router: ModelRouter, selection: ScreenSelectionStore) { self.router = router; self.selection = selection }

    func capture(_ mode: CaptureMode) {
        work = Task {
            capturing = true; defer { capturing = false }
            do {
                WindowManager.shared.hidePalette()
                guard let s = try await capturer.capture(mode: mode) else { return }
                try await load(s.image, label: s.label)
            } catch { self.error = "Capture failed: \(error.localizedDescription). If macOS blocked it, check Screen Recording in System Settings." }
        }
    }
    func open(_ url: URL) async throws { try await load(OCREngine.load(url), label: url.lastPathComponent) }
    func pick() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        guard p.runModal() == .OK, let url = p.url else { return }
        work = Task { do { try await open(url) } catch { self.error = error.localizedDescription } }
    }
    private func load(_ box: ImageBox, label: String) async throws {
        busy = true; defer { busy = false }
        image = box; self.label = label; region = nil; answerText = nil
        let r = try await OCREngine.analyze(box)
        ocr = r; text = r.text
        await selection.set(.init(image: box, label: label, capturedAt: .now))
    }
    func discard() {
        work?.cancel()
        image = nil; ocr = nil; text = ""; region = nil; answerText = nil; label = ""
        let s = selection
        Task { await s.set(nil) }
    }

    /// Burns a black box into the in-memory image and re-runs OCR, so the covered pixels never reach a model.
    func redactRegion() {
        guard let image, let region else { return }
        let w = image.image.width, h = image.image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.draw(image.image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var r = PixelMapper.pixels(region, width: w, height: h)
        r.origin.y = CGFloat(h) - r.maxY
        ctx.setFillColor(.black); ctx.fill(r)
        guard let out = ctx.makeImage() else { return }
        work = Task { try? await load(ImageBox(image: out), label: label + " (redacted)") }
    }
    func cropToRegion() {
        guard let image, let region, let out = image.image.cropping(to: PixelMapper.pixels(region, width: image.image.width, height: image.image.height)) else { return }
        work = Task { try? await load(ImageBox(image: out), label: label + " (cropped)") }
    }

    func answer(_ question: String, onToken: (@Sendable (String) async -> Void)? = nil) async throws -> String {
        guard let image, let ocr else { throw AgentError.precondition("Select something to look at first.") }
        var img = image, visible = text
        if let region {
            if let c = image.image.cropping(to: PixelMapper.pixels(region, width: image.image.width, height: image.image.height)) { img = ImageBox(image: c) }
            visible = ocr.text(in: region)
        }
        if UserDefaults.standard.bool(forKey: SettingKey.redactText) { visible = SensitiveText.redact(visible) }
        var visual = OCREngine.describe(labels: ocr.labels, objects: ocr.objects)
        if let v = await router.vision() {
            let side = max(256, UserDefaults.standard.integer(forKey: SettingKey.imageMaxSide))
            let seen = try await v.answerVisualQuestion(Self.downsample(img, maxSide: side), question: question)
            visual = [visual, seen].compactMap { $0 }.joined(separator: "\n")
        }
        return try await router.complete(PromptBuilder.screen(question: question, ocr: String(visible.prefix(await router.contextBudgetChars())), accessibility: nil, visual: visual), onToken: onToken)
    }
    static func downsample(_ box: ImageBox, maxSide: Int) -> ImageBox {
        let w = box.image.width, h = box.image.height, m = max(w, h)
        guard m > maxSide else { return box }
        let s = CGFloat(maxSide) / CGFloat(m), nw = Int(CGFloat(w) * s), nh = Int(CGFloat(h) * s)
        guard let ctx = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return box }
        ctx.interpolationQuality = .high
        ctx.draw(box.image, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage().map(ImageBox.init) ?? box
    }
    func ask(_ question: String) {
        work?.cancel()
        work = Task {
            busy = true; answerText = ""; error = nil
            defer { busy = false }
            do { answerText = try await answer(question) }
            catch is CancellationError { answerText = nil }
            catch { answerText = nil; self.error = error.localizedDescription }
        }
    }
    func cancel() { work?.cancel(); capturer.cancel(); busy = false }

    func export(_ kind: String) {
        guard let ocr else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = "Screen Text.\(kind)"
        guard p.runModal() == .OK, let url = p.url else { return }
        let data: Data
        switch kind {
        case "json": data = (try? JSONEncoder().encode(ocr.lines)) ?? Data()
        case "csv": data = Data(TabularExport.csv(ocr.tables.first ?? text.components(separatedBy: "\n").map { [$0] }).utf8)
        default: data = Data(([text] + ocr.tables.map(TabularExport.markdown)).joined(separator: "\n\n").utf8)
        }
        do { try data.write(to: url, options: .atomic) } catch { self.error = error.localizedDescription }
    }
}

struct ScreenshotPreview: View {
    let image: ImageBox
    let lines: [OCRLine]
    var objects: [DetectedObject] = []
    @Binding var region: CGRect?
    var body: some View {
        Image(decorative: image.image, scale: 1).resizable().aspectRatio(contentMode: .fit)
            .overlay {
                GeometryReader { g in
                    ForEach(lines) { l in
                        Rectangle().strokeBorder(l.uncertain ? Theme.warning : Theme.secondary.opacity(0.55), lineWidth: 1)
                            .frame(width: l.box.width * g.size.width, height: l.box.height * g.size.height)
                            .position(x: l.box.midX * g.size.width, y: l.box.midY * g.size.height)
                    }
                    ForEach(objects) { o in
                        Rectangle().strokeBorder(Theme.warning, lineWidth: 2)
                            .overlay(alignment: .topLeading) {
                                Text("\(o.label) \(Int(o.confidence * 100))%").font(.caption2.bold()).padding(.horizontal, 4).padding(.vertical, 1)
                                    .background(Theme.warning).foregroundStyle(.black)
                            }
                            .frame(width: o.box.width * g.size.width, height: o.box.height * g.size.height)
                            .position(x: o.box.midX * g.size.width, y: o.box.midY * g.size.height)
                    }
                    if let r = region {
                        Rectangle().fill(Theme.accent.opacity(0.14)).overlay(Rectangle().strokeBorder(Theme.accent, lineWidth: 2))
                            .frame(width: r.width * g.size.width, height: r.height * g.size.height)
                            .position(x: r.midX * g.size.width, y: r.midY * g.size.height)
                    }
                    Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 4).onChanged { v in
                        let a = v.startLocation, b = v.location
                        region = CGRect(x: min(a.x, b.x) / g.size.width, y: min(a.y, b.y) / g.size.height, width: abs(a.x - b.x) / g.size.width, height: abs(a.y - b.y) / g.size.height)
                            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                    })
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .accessibilityLabel("Captured image. Drag to select a region.")
    }
}

struct ScreenIntelligenceView: View {
    @Bindable var model: ScreenModel
    @State private var question = ""
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                ForEach(CaptureMode.allCases) { m in
                    Button(m == .region ? "Region" : m.title, systemImage: m.symbol) { model.capture(m) }
                        .help(m == .region ? "Pick a display, then drag to select a region and crop" : "Choose a \(m.title.lowercased()) in the macOS picker")
                }
                Button("Open Image…", systemImage: "photo") { model.pick() }
                Spacer()
                if model.capturing { Label("Screen capture active", systemImage: "record.circle").foregroundStyle(Theme.destructive) }
            }
            if let e = model.error { ErrorBanner(message: e) { model.error = nil } }
            if let image = model.image {
                HSplitView {
                    VStack(alignment: .leading) {
                        ScreenshotPreview(image: image, lines: model.ocr?.lines ?? [], objects: model.ocr?.objects ?? [], region: $model.region)
                        HStack {
                            Text(model.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            if model.region != nil {
                                Button("Crop") { model.cropToRegion() }
                                Button("Redact") { model.redactRegion() }
                                Button("Clear Selection") { model.region = nil }
                            }
                            Button("Discard") { model.discard() }
                        }.controlSize(.small)
                    }.frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity).padding(.trailing, 8)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Recognized text").font(.headline)
                            if let l = model.ocr?.language { Text(l).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Menu("Export") {
                                Button("Markdown") { model.export("md") }
                                Button("JSON with boxes and confidence") { model.export("json") }
                                Button("CSV") { model.export("csv") }
                            }.fixedSize()
                        }
                        TextEditor(text: $model.text).font(.callout).frame(minHeight: 90, maxHeight: 200).accessibilityLabel("Recognized text, editable")
                        if let o = model.ocr {
                            let unsure = o.lines.filter(\.uncertain).count
                            Text("\(o.lines.count) lines · \(unsure) low-confidence · \(o.tables.count) tables" + (o.barcodes.isEmpty ? "" : " · \(o.barcodes.count) barcodes") + (o.labels.isEmpty ? "" : " · looks like: \(o.labels.joined(separator: ", "))"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Divider()
                        Text(model.region == nil ? "Ask about this capture" : "Ask about the selected region").font(.headline)
                        HStack {
                            TextField("What does this error mean?", text: $question).onSubmit { model.ask(question) }.accessibilityIdentifier("screen.question")
                            if model.busy { Button("Cancel") { model.cancel() } }
                            else { Button("Ask") { model.ask(question) }.disabled(question.isEmpty) }
                        }
                        ScrollView {
                            if let a = model.answerText {
                                if a.isEmpty { LoadingSkeleton() } else {
                                    VStack(alignment: .leading) {
                                        Label("Generated by the model from recognized text; verify against the image.", systemImage: "sparkles").font(.caption2).foregroundStyle(.secondary)
                                        MarkdownRenderer(text: a)
                                    }
                                }
                            }
                        }
                    }.frame(minWidth: 300, maxWidth: .infinity).padding(.leading, 8)
                }
            } else {
                Spacer()
                if model.busy { ProgressView("Reading image…") }
                else { EmptyStateView(symbol: "macwindow.on.rectangle", title: "Nothing selected", message: "Pick a window, app or display in the macOS picker, or open a screenshot. Nothing is recorded in the background, and captures stay in memory until you discard them.") }
                Spacer()
            }
        }
        .padding()
        .navigationTitle("Screen Intelligence")
    }
}
