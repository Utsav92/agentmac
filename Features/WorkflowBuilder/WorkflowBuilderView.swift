import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct WorkflowNodeView: View {
    let node: WorkflowNodeDef
    var status: String?
    var selected: Bool
    var connecting: Bool
    var onInput: () -> Void
    var onOutput: () -> Void
    static let size = CGSize(width: 210, height: 86)

    var body: some View {
        let spec = try? ToolRegistry.standard.tool(node.tool).spec
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(spec?.name ?? node.tool).font(.callout.weight(.semibold)).lineLimit(1)
                Spacer()
                if let status { Image(systemName: icon(status)).foregroundStyle(color(status)) }
            }
            Text(node.id).font(.caption.monospaced()).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                if let spec { PermissionBadge(risk: spec.risk) }
                if node.loop != nil { Image(systemName: "repeat").font(.caption2) }
                if node.condition != nil { Image(systemName: "arrow.triangle.branch").font(.caption2) }
            }
        }
        .padding(10).frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Theme.accent : .primary.opacity(0.12), lineWidth: selected ? 2 : 1))
        .overlay(alignment: .leading) { port("Input of \(node.id), accepts: \(spec?.input.map(\.name).joined(separator: ", ") ?? "")", filled: connecting, action: onInput).offset(x: -9) }
        .overlay(alignment: .trailing) { port("Output of \(node.id), provides: \(spec?.output.joined(separator: ", ") ?? "")", filled: false, action: onOutput).offset(x: 9) }
        .shadow(color: .black.opacity(0.08), radius: 5, y: 2)
    }
    private func port(_ label: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle().fill(filled ? Theme.ai : Theme.accent).frame(width: 18, height: 18).overlay(Circle().strokeBorder(.white, lineWidth: 2))
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
    private func icon(_ s: String) -> String { ["completed": "checkmark.circle.fill", "failed": "xmark.octagon.fill", "skipped": "minus.circle", "running": "arrow.triangle.2.circlepath"][s] ?? "circle" }
    private func color(_ s: String) -> Color { ["completed": Theme.success, "failed": Theme.destructive, "running": Theme.accent][s] ?? .secondary }
}

struct WorkflowConnection: Shape {
    var from: CGPoint
    var to: CGPoint
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: from)
        let dx = max(40, abs(to.x - from.x) / 2)
        p.addCurve(to: to, control1: CGPoint(x: from.x + dx, y: from.y), control2: CGPoint(x: to.x - dx, y: to.y))
        return p
    }
}

struct WorkflowBuilderView: View {
    let app: AppModel
    @Query(sort: \WorkflowRecord.updatedAt, order: .reverse) private var saved: [WorkflowRecord]
    @State private var flow = WorkflowDefinition.templates[1]
    @State private var selected: String?
    @State private var linkFrom: String?
    @State private var dragOrigin: CGPoint?
    @State private var statuses: [String: String] = [:]
    @State private var message: String?
    @State private var argText = ""
    @State private var running: Task<Void, Never>?
    @State private var showPreview = false

    var body: some View {
        HSplitView {
            VStack(alignment: .leading) {
                List {
                    Section("Templates") {
                        ForEach(WorkflowDefinition.templates, id: \.name) { t in
                            Button(t.name) { var c = t; c.id = UUID(); load(c) }.buttonStyle(.plain)
                        }
                    }
                    Section("Saved") {
                        ForEach(saved) { r in
                            HStack {
                                Button(r.name) {
                                    if let w = try? WorkflowDefinition.decodeValidated(r.workflowDefinition, registry: .standard) { load(w) } else { message = "That workflow no longer validates." }
                                }.buttonStyle(.plain)
                                Spacer()
                                Button { app.context.delete(r); try? app.context.save() } label: { Image(systemName: "trash") }.buttonStyle(.plain).accessibilityLabel("Delete \(r.name)")
                            }
                        }
                    }
                }
                Menu("Add Node", systemImage: "plus") {
                    ForEach(ToolSpec.Category.allCases, id: \.self) { cat in
                        Menu(cat.rawValue) {
                            ForEach(ToolRegistry.standard.specs.filter { $0.category == cat }, id: \.id) { s in Button(s.name) { add(s) } }
                        }
                    }
                }.padding(8)
            }
            .frame(minWidth: 180, idealWidth: 200, maxWidth: 260)

            VStack(spacing: 0) {
                HStack {
                    TextField("Name", text: $flow.name).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
                    Spacer()
                    Menu("File") {
                        Button("Save") { save() }
                        Button("Duplicate") { flow.id = UUID(); flow.name += " copy"; save() }
                        Button("Export…") { export() }
                        Button("Import…") { importFile() }
                    }.fixedSize()
                    if running != nil { Button("Stop", role: .destructive) { running?.cancel(); app.approvalCenter.rejectAll() } }
                    else {
                        Button("Preview") { showPreview = true }
                        Button("Run…", systemImage: "play.fill") { run() }.buttonStyle(.glassProminent).tint(Theme.accent)
                    }
                }.padding(10)
                if let message { ErrorBanner(message: message) { self.message = nil }.padding(.horizontal, 10) }
                if linkFrom != nil { Text("Click the input port of the node that should receive “\(linkFrom!)”").font(.caption).foregroundStyle(Theme.ai) }
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        ForEach(flow.nodes) { n in
                            ForEach(n.dependsOn, id: \.self) { d in
                                if let src = flow.nodes.first(where: { $0.id == d }) {
                                    WorkflowConnection(from: CGPoint(x: src.x + WorkflowNodeView.size.width, y: src.y + WorkflowNodeView.size.height / 2), to: CGPoint(x: n.x, y: n.y + WorkflowNodeView.size.height / 2))
                                        .stroke(Theme.accent.opacity(0.6), lineWidth: 2)
                                }
                            }
                        }
                        ForEach(flow.nodes) { n in
                            WorkflowNodeView(node: n, status: statuses[n.id], selected: selected == n.id, connecting: linkFrom != nil, onInput: { connect(to: n.id) }, onOutput: { linkFrom = linkFrom == n.id ? nil : n.id })
                                .onTapGesture { select(n.id) }
                                .gesture(DragGesture(coordinateSpace: .named("canvas")).onChanged { v in
                                    guard let i = flow.nodes.firstIndex(where: { $0.id == n.id }) else { return }
                                    let o = dragOrigin ?? CGPoint(x: n.x, y: n.y)
                                    dragOrigin = o
                                    flow.nodes[i].x = max(0, o.x + v.translation.width); flow.nodes[i].y = max(0, o.y + v.translation.height)
                                }.onEnded { _ in dragOrigin = nil })
                                .offset(x: n.x, y: n.y)
                        }
                    }
                    .frame(width: 1400, height: 900, alignment: .topLeading)
                    .coordinateSpace(name: "canvas")
                }
                .background(.quaternary.opacity(0.25))
            }
            .frame(minWidth: 380, maxWidth: .infinity)

            if let id = selected, let i = flow.nodes.firstIndex(where: { $0.id == id }) {
                Form {
                    Section(id) {
                        Text((try? ToolRegistry.standard.tool(flow.nodes[i].tool).spec.summary) ?? "").font(.caption)
                        TextEditor(text: $argText).font(.system(.caption, design: .monospaced)).frame(height: 150).accessibilityLabel("Node arguments as JSON")
                        Button("Apply Arguments") {
                            do { flow.nodes[i].arguments = try JSONDecoder().decode(ToolArguments.self, from: Data(argText.utf8)); message = nil } catch { message = "Arguments must be a JSON object." }
                        }
                    }
                    Section("Error handling") {
                        Stepper("Retries: \(flow.nodes[i].retries)", value: $flow.nodes[i].retries, in: 0...2)
                        Toggle("Continue if this fails", isOn: $flow.nodes[i].continueOnError)
                    }
                    Section("Connections") {
                        ForEach(flow.nodes[i].dependsOn, id: \.self) { d in
                            HStack { Text(d); Spacer(); Button("Disconnect") { flow.nodes[i].dependsOn.removeAll { $0 == d } } }
                        }
                        Picker("Run only if", selection: Binding(get: { flow.nodes[i].condition?.node ?? "" }, set: { flow.nodes[i].condition = $0.isEmpty ? nil : .init(node: $0, contains: "", negate: false) })) {
                            Text("Always").tag("")
                            ForEach(flow.nodes[i].dependsOn, id: \.self) { Text("output of \($0)…").tag($0) }
                        }
                        if flow.nodes[i].condition != nil {
                            TextField("contains", text: Binding(get: { flow.nodes[i].condition?.contains ?? "" }, set: { flow.nodes[i].condition?.contains = $0 }))
                            Toggle("Invert", isOn: Binding(get: { flow.nodes[i].condition?.negate ?? false }, set: { flow.nodes[i].condition?.negate = $0 }))
                        }
                    }
                    Section("Bounded loop") {
                        Toggle("Repeat for each item", isOn: Binding(get: { flow.nodes[i].loop != nil }, set: { flow.nodes[i].loop = $0 ? .init(over: "$input.files", maxIterations: 20) : nil }))
                        if flow.nodes[i].loop != nil {
                            TextField("List", text: Binding(get: { flow.nodes[i].loop?.over ?? "" }, set: { flow.nodes[i].loop?.over = $0 }))
                            Stepper("At most \(flow.nodes[i].loop?.maxIterations ?? 0) items", value: Binding(get: { flow.nodes[i].loop?.maxIterations ?? 1 }, set: { flow.nodes[i].loop?.maxIterations = $0 }), in: 1...WorkflowDefinition.maxIterations)
                        }
                    }
                    Button("Delete Node", role: .destructive) {
                        flow.nodes.remove(at: i)
                        for j in flow.nodes.indices { flow.nodes[j].dependsOn.removeAll { $0 == id } }
                        selected = nil
                    }
                }
                .formStyle(.grouped).frame(minWidth: 250, idealWidth: 270, maxWidth: 330)
            }
        }
        .navigationTitle("Workflows")
        .sheet(isPresented: $showPreview) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Execution preview: \(flow.name)").font(.title3.bold())
                if let order = try? PlanValidator.topological(flow.nodes.map { ($0.id, $0.dependsOn) }) {
                    ForEach(Array(order.enumerated()), id: \.offset) { n, id in
                        if let node = flow.nodes.first(where: { $0.id == id }), let spec = try? ToolRegistry.standard.tool(node.tool).spec {
                            HStack { Text("\(n + 1).").monospacedDigit(); Text(spec.name); Spacer(); PermissionBadge(risk: spec.risk); if spec.risk.requiresApproval { Text("will ask").font(.caption).foregroundStyle(Theme.warning) } }
                        }
                    }
                }
                if let e = validationError() { ErrorBanner(message: e) {} }
                HStack { Spacer(); Button("Close") { showPreview = false }.keyboardShortcut(.defaultAction) }
            }.padding(20).frame(width: 460)
        }
    }

    private func validationError() -> String? {
        do { try flow.validate(registry: .standard); return nil } catch { return error.localizedDescription }
    }
    private func load(_ w: WorkflowDefinition) { flow = w; selected = nil; statuses = [:]; linkFrom = nil; message = nil }
    private func select(_ id: String) {
        selected = id
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        argText = flow.nodes.first { $0.id == id }.flatMap { try? String(decoding: e.encode($0.arguments), as: UTF8.self) } ?? "{}"
    }
    private func add(_ spec: ToolSpec) {
        var n = 1
        while flow.nodes.contains(where: { $0.id == "node\(n)" }) { n += 1 }
        let args = Dictionary(uniqueKeysWithValues: spec.input.filter(\.required).map { ($0.name, JSONValue.string("$input.\($0.name)")) })
        flow.nodes.append(.init(id: "node\(n)", tool: spec.id, arguments: args, dependsOn: [], retries: 0, continueOnError: false, x: 60 + Double(n * 24), y: 360 + Double(n * 18)))
        select("node\(n)")
    }
    private func connect(to id: String) {
        guard let from = linkFrom, from != id, let i = flow.nodes.firstIndex(where: { $0.id == id }) else { return }
        linkFrom = nil
        guard !flow.nodes[i].dependsOn.contains(from) else { return }
        var next = flow.nodes
        next[i].dependsOn.append(from)
        do { _ = try PlanValidator.topological(next.map { ($0.id, $0.dependsOn) }); flow.nodes = next } catch { message = "That connection would create a cycle." }
    }
    private func save() {
        if let e = validationError() { message = e; return }
        let w = flow, store = app.deps.store
        Task { do { try await store.saveWorkflow(id: w.id, name: w.name, definition: try JSONEncoder().encode(w)) } catch { message = error.localizedDescription } }
    }
    private func export() {
        let p = NSSavePanel(); p.allowedContentTypes = [.json]; p.nameFieldStringValue = "\(flow.name).json"
        guard p.runModal() == .OK, let url = p.url else { return }
        do { try JSONValue.canonicalEncoder.encode(flow).write(to: url, options: .atomic) } catch { message = error.localizedDescription }
    }
    private func importFile() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let url = p.url else { return }
        do { var w = try WorkflowDefinition.decodeValidated(Data(contentsOf: url), registry: .standard); w.id = UUID(); load(w) } catch { message = error.localizedDescription }
    }
    private func run() {
        if let e = validationError() { message = e; return }
        // Scope comes only from what the user picks now. A workflow file cannot carry permissions.
        let text = String(describing: flow.nodes)
        var inputs: ToolArguments = [:], read: [URL] = [], write: [URL] = []
        if text.contains("input.folder") {
            guard let u = AppModel.pickFolder("Choose the folder this workflow will work in.") else { return }
            inputs["folder"] = .string(u.path(percentEncoded: false)); read.append(u); write.append(u)
        }
        if text.contains("input.files") {
            let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.message = "Choose the input files."
            guard p.runModal() == .OK else { return }
            inputs["files"] = .array(p.urls.map { .string($0.path(percentEncoded: false)) }); read += p.urls
        }
        if text.contains("input.output") {
            guard let u = AppModel.pickFolder("Choose where this workflow may save its output.") else { return }
            inputs["output"] = .string(String(u.path(percentEncoded: false).trimmingSuffix("/"))); write.append(u)
        }
        statuses = [:]; message = nil
        let w = flow, engine = app.deps.workflowEngine(presenter: app.approvalCenter), scope = app.permissions.scope(read: read, write: write)
        running = Task {
            let r = await engine.run(w, inputs: inputs, scope: scope) { id, s in await MainActor.run { statuses[id] = s } }
            message = r.error ?? "Workflow finished. File changes can be undone from Activity."
            running = nil
        }
    }
}

extension String {
    func trimmingSuffix(_ s: String) -> Substring { hasSuffix(s) ? dropLast(s.count) : self[...] }
}
