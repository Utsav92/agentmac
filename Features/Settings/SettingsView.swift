import AVFoundation
import Charts
import ServiceManagement
import SwiftUI

struct KeyboardShortcutRecorder: View {
    var title: String
    @Binding var value: String
    var body: some View {
        Picker(title, selection: $value) { ForEach(HotKeyPreset.allCases) { Text($0.rawValue).tag($0.rawValue) } }
            .onChange(of: value) { WindowManager.shared.registerHotKeys() }
    }
}

struct ResourceUsageChart: View {
    @State private var samples: [(Int, Double)] = []
    var body: some View {
        Chart(samples, id: \.0) { s in
            AreaMark(x: .value("Time", s.0), y: .value("MB", s.1)).foregroundStyle(Theme.gradient.opacity(0.35))
            LineMark(x: .value("Time", s.0), y: .value("MB", s.1)).foregroundStyle(Theme.accent)
        }
        .chartXAxis(.hidden).chartYAxisLabel("MB").frame(height: 110)
        .task {
            var t = 0
            while !Task.isCancelled {
                samples.append((t, Double(ResourceMonitor.footprintBytes()) / 1_048_576)); t += 1
                if samples.count > 90 { samples.removeFirst() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

struct SettingsView: View {
    let app: AppModel
    @AppStorage(SettingKey.appearance) private var appearance = "system"
    @AppStorage(SettingKey.showMenuBar) private var menuBar = true
    @AppStorage(SettingKey.hotKey) private var hotKey = HotKeyPreset.optionSpace.rawValue
    @AppStorage(SettingKey.voiceHotKey) private var voiceHotKey = HotKeyPreset.controlOptionV.rawValue
    @AppStorage(SettingKey.defaultSection) private var defaultSection = "home"
    @AppStorage(SettingKey.languageModel) private var language = "apple-foundation"
    @AppStorage(SettingKey.visionModel) private var vision = ""
    @AppStorage(SettingKey.embeddingModel) private var embedding = "apple-nl"
    @AppStorage(SettingKey.contextSize) private var contextSize = 4096
    @AppStorage(SettingKey.temperature) private var temperature = 0.3
    @AppStorage(SettingKey.topP) private var topP = 0.95
    @AppStorage(SettingKey.maxTokens) private var maxTokens = 900
    @AppStorage(SettingKey.imageMaxSide) private var imageMaxSide = 1024
    @AppStorage(SettingKey.memoryBudgetGB) private var budget = 8.0
    @AppStorage(SettingKey.autoUnloadMinutes) private var autoUnload = 10
    @AppStorage(SettingKey.microphoneID) private var mic = ""
    @AppStorage(SettingKey.speechLocale) private var locale = "en-US"
    @AppStorage(SettingKey.voiceID) private var voiceID = ""
    @AppStorage(SettingKey.speechEngine) private var speechEngine = "apple"
    @AppStorage(SettingKey.speechRate) private var rate = 0.5
    @AppStorage(SettingKey.speakResponses) private var speak = false
    @AppStorage(SettingKey.redactText) private var redact = true
    @AppStorage(SettingKey.disabledTools) private var disabledTools = ""
    @AppStorage(SettingKey.maxSteps) private var maxSteps = 20
    @AppStorage(SettingKey.approvalMinutes) private var approvalMinutes = 5
    @AppStorage(SettingKey.stepTimeout) private var timeout = 120.0
    @AppStorage(SettingKey.memoryEnabled) private var memory = true
    @AppStorage(SettingKey.memoryRetentionDays) private var retention = 0
    @AppStorage(SettingKey.activityHistory) private var activity = true
    @State private var approvedApps = AXPolicy.authorizedApps().sorted()
    @AppStorage(SettingKey.skydiveAskEveryStep) private var skydiveAskEveryStep = false
    @AppStorage(SettingKey.skydiveFullAccess) private var skydiveFullAccess = true
    @State private var blockedApps = AXPolicy.blockedApps().sorted()
    @State private var message: String?
    @State private var confirmDelete = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var refresh = 0

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { form {
                Toggle("Launch at login", isOn: $launchAtLogin).onChange(of: launchAtLogin) { _, on in
                    do { if on { try SMAppService.mainApp.register() } else if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } } catch { message = "macOS refused: \(error.localizedDescription)" }
                }
                Picker("Appearance", selection: $appearance) { Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark") }
                Toggle("Show menu bar icon", isOn: $menuBar)
                KeyboardShortcutRecorder(title: "Command palette shortcut", value: $hotKey)
                if let p = WindowManager.shared.hotKeyProblem { Text(p).font(.caption).foregroundStyle(Theme.warning) }
                Picker("Open to", selection: $defaultSection) { ForEach(AppSection.allCases) { Text($0.title).tag($0.rawValue) } }
                LabeledContent("Language", value: "Follows System Settings")
            } }
            Tab("AI", systemImage: "sparkles") { form {
                ModelSelector(app: app, selection: $language)
                Picker("Vision model", selection: $vision) {
                    Text("First installed").tag("")
                    ForEach(ModelCatalog.all.filter { $0.kind == .vision }) { Text($0.name).tag($0.id) }
                }
                Picker("Embedding model", selection: $embedding) {
                    Text("Apple sentence embedding (built in)").tag("apple-nl")
                    ForEach(ModelCatalog.all.filter { $0.kind == .embedding }) { Text($0.name).tag($0.id) }
                }
                Text("Changing the embedding model re-indexes files on the next index update.").font(.caption).foregroundStyle(.secondary)
                Stepper("Context size: \(contextSize) tokens", value: $contextSize, in: 2048...32768, step: 1024)
                LabeledContent("Temperature \(temperature, format: .number.precision(.fractionLength(2)))") { Slider(value: $temperature, in: 0...1) }
                LabeledContent("Top-p (MLX) \(topP, format: .number.precision(.fractionLength(2)))") { Slider(value: $topP, in: 0.1...1) }
                Stepper("Maximum response tokens: \(maxTokens)", value: $maxTokens, in: 128...4096, step: 128)
                Stepper("Vision image size: \(imageMaxSide) px", value: $imageMaxSide, in: 384...2048, step: 128)
                Stepper("Model memory budget: \(Int(budget)) GB", value: $budget, in: 2...64, step: 1)
                Stepper(autoUnload == 0 ? "Automatic unloading: off" : "Unload idle models after \(autoUnload) min", value: $autoUnload, in: 0...120, step: 5)
            } }
            Tab("Voice", systemImage: "mic") { form {
                Picker("Microphone", selection: $mic) {
                    Text("System default").tag("")
                    ForEach(AudioDevices.inputs()) { Text($0.name).tag($0.id) }
                }
                Picker("Recognition engine", selection: $speechEngine) {
                    Text("Apple on-device (live transcript)").tag("apple")
                    ForEach(ModelCatalog.all.filter { $0.kind == .speech }) { m in
                        Text(app.models.isInstalled(m) ? "\(m.name) (transcribes when you stop)" : "\(m.name) — download in Models first").tag(m.id)
                    }
                }
                Picker("Recognition language", selection: $locale) {
                    ForEach(["en-US", "en-GB", "en-IN", "hi-IN", "de-DE", "fr-FR", "es-ES", "ja-JP"], id: \.self) { Text(Locale.current.localizedString(forIdentifier: $0) ?? $0).tag($0) }
                }
                Picker("Voice", selection: $voiceID) {
                    Text("Default for language").tag("")
                    ForEach(AVSpeechSynthesisVoice.speechVoices().filter { $0.language == locale }, id: \.identifier) { Text($0.name).tag($0.identifier) }
                }
                LabeledContent("Speaking rate") { Slider(value: $rate, in: 0.3...0.65) }
                Toggle("Speak responses aloud", isOn: $speak)
                KeyboardShortcutRecorder(title: "Push-to-talk shortcut", value: $voiceHotKey)
            } }
            Tab("Screen", systemImage: "macwindow") { form {
                LabeledContent("Capture selection", value: "macOS system picker, every time")
                LabeledContent("Screenshot retention", value: "Memory only; discarded on Discard or Quit")
                Toggle("Redact detected keys, passwords and card numbers before text reaches a model", isOn: $redact)
            } }
            Tab("Automation", systemImage: "hand.tap") { form {
                Section("Skydive") {
                    Toggle("Full access to all apps", isOn: $skydiveFullAccess)
                    Text("On: Skydive can use any app, except those on your blocked list, terminals, code and script tools, System Settings and password managers. Off: only the apps under Authorized applications.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Ask before every step", isOn: $skydiveAskEveryStep)
                    Text("Off: opening apps and files, clicking and typing happen without asking, and AgentMac still asks before sending, deleting or buying. Start Skydive with ⌃⌥S, stop it by pressing Esc twice.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Authorized applications") { appList($approvedApps, key: "automation.approvedApps") }
                Section("Blocked applications") { appList($blockedApps, key: "automation.blockedApps") }
                Section("Limits") {
                    Stepper("Maximum workflow steps: \(maxSteps)", value: $maxSteps, in: 1...100)
                    Stepper("Step timeout: \(Int(timeout)) s", value: $timeout, in: 15...600, step: 15)
                    Stepper("Approvals expire after \(approvalMinutes) min", value: $approvalMinutes, in: 1...30)
                    Text("Every change to files or other apps asks for confirmation. This cannot be turned off.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Enabled tools") {
                    ForEach(ToolRegistry.standard.specs, id: \.id) { s in
                        Toggle(isOn: Binding(
                            get: { !disabledTools.split(separator: ",").contains(Substring(s.id)) },
                            set: { on in
                                var set = Set(disabledTools.split(separator: ",").map(String.init))
                                if on { set.remove(s.id) } else { set.insert(s.id) }
                                disabledTools = set.sorted().joined(separator: ",")
                            })) { HStack { Text(s.name); Spacer(); PermissionBadge(risk: s.risk) } }
                    }
                }
            } }
            Tab("Memory", systemImage: "brain") { form {
                Toggle("Enable memory", isOn: $memory)
                Stepper(retention == 0 ? "Keep memories until I delete them" : "New memories expire after \(retention) days", value: $retention, in: 0...365, step: 30)
                Toggle("Private session (nothing from conversations is saved)", isOn: Binding(get: { app.privateSession }, set: { app.privateSession = $0 }))
                Button("View Stored Memory") { app.section = .memory }
                Button("Clear Search Index") {
                    let r = app.deps.retriever
                    Task { do { try await r.clear(); message = "Index cleared. Use Update Index in Documents to rebuild it." } catch { message = error.localizedDescription } }
                }
            } }
            Tab("Privacy", systemImage: "lock.shield") { form {
                Section("macOS permissions") {
                    ForEach(SystemPermission.allCases) { p in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(p.rawValue); Text(p.why).font(.caption).foregroundStyle(.secondary)
                                Text(p.status).font(.caption).foregroundStyle(p.status == "Authorized" ? Theme.success : .secondary)
                            }
                            Spacer()
                            Button("Open System Settings") { p.openSettings() }.controlSize(.small)
                        }
                    }.id(refresh)
                    Button("Refresh Status") { refresh += 1 }
                    Text("After granting Screen Recording or Accessibility, macOS may require you to restart AgentMac.").font(.caption).foregroundStyle(.secondary)
                }
                Section("File access grants") {
                    if app.permissions.grants.isEmpty { Text("None").foregroundStyle(.secondary) }
                    ForEach(app.permissions.grants) { g in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(g.path); Text((g.write ? "Read & write" : "Read only") + (g.session ? " · this session" : " · persistent") + (g.expires.map { " · until \($0.formatted())" } ?? "")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Revoke") { Task { await app.permissions.revoke(g) } }.controlSize(.small)
                        }
                    }
                    HStack {
                        Button("Grant Read Access…") { grant(write: false, session: false, hours: nil) }
                        Button("Grant Write for This Session…") { grant(write: true, session: true, hours: nil) }
                        Button("Grant Write for 1 Hour…") { grant(write: true, session: false, hours: 1) }
                    }.controlSize(.small)
                }
                Section("Data") {
                    Toggle("Keep activity history", isOn: $activity)
                    Button("Delete All Local Data…", role: .destructive) { confirmDelete = true }
                    Text("Removes conversations, memory, tasks, grants, workflows and the search index. Downloaded models and your own files are not touched.").font(.caption).foregroundStyle(.secondary)
                }
            } }
            Tab("Performance", systemImage: "gauge.with.dots.needle.50percent") { form {
                ResourceUsageChart()
                LabeledContent("Thermal state", value: ResourceMonitor.thermal)
                LabeledContent("Physical memory", value: "\(Int(ResourceMonitor.physicalGB)) GB")
                LabeledContent("Free storage", value: "\(Int(ResourceMonitor.freeDiskGB())) GB")
                LabeledContent("Index size", value: size(app.deps.paths.index))
                LabeledContent("Model cache size", value: size(app.deps.paths.models))
                Button("Benchmark Models…") { app.section = .models }
            } }
            Tab("About", systemImage: "info.circle") { form {
                LabeledContent("AgentMac", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                Section("Third-party software") {
                    Text("mlx-swift-lm 2.31.3 and mlx-swift — MIT, © Apple Inc.\nswift-transformers — Apache-2.0, Hugging Face\nTransitive packages and exact versions are listed in Package.resolved.").font(.caption)
                }
                Section("Model licenses") { ForEach(ModelCatalog.all) { LabeledContent($0.name, value: $0.license).font(.caption) } }
                Section("Privacy policy") { Text("AgentMac has no account, analytics or telemetry. Inference runs on this Mac. The app contacts huggingface.co only when you press Download on a model.").font(.caption) }
                Section("Diagnostics") {
                    Button("Copy System Diagnostics") {
                        let text = "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)\nMemory \(Int(ResourceMonitor.physicalGB)) GB\nThermal \(ResourceMonitor.thermal)\nFoundation Models: \(AppleFoundationProvider.unavailableReason ?? "available")\n" + SystemPermission.allCases.map { "\($0.rawValue): \($0.status)" }.joined(separator: "\n")
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
                    }
                }
            } }
        }
        .navigationTitle("Settings")
        .alert("AgentMac", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") {} } message: { Text(message ?? "") }
        .confirmationDialog("Delete all AgentMac data on this Mac?", isPresented: $confirmDelete) {
            Button("Delete All Local Data", role: .destructive) { Task { await app.deleteAllData() } }
        } message: { Text("This cannot be undone, including the ability to undo past file operations.") }
    }

    private func form(@ViewBuilder _ content: () -> some View) -> some View {
        Form(content: content).formStyle(.grouped)
    }
    private func grant(write: Bool, session: Bool, hours: Int?) {
        guard let u = AppModel.pickFolder(write ? "Choose a folder AgentMac may propose changes in." : "Choose a folder AgentMac may read.") else { return }
        do { try app.permissions.grant(u, write: write, sessionOnly: session, expires: hours.map { Date.now.addingTimeInterval(Double($0) * 3600) }) } catch { message = error.localizedDescription }
    }
    private func size(_ url: URL) -> String {
        let fm = FileManager.default
        var total = 0
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) { for case let f as URL in e { total += (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 } }
        if total == 0 { total = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        return ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file)
    }
    @ViewBuilder private func appList(_ list: Binding<[String]>, key: String) -> some View {
        ForEach(list.wrappedValue, id: \.self) { id in
            HStack {
                Text(id); Spacer()
                Button("Remove") { list.wrappedValue.removeAll { $0 == id }; UserDefaults.standard.set(list.wrappedValue, forKey: key) }.controlSize(.small)
            }
        }
        Button("Add Application…") {
            let p = NSOpenPanel()
            p.directoryURL = URL(filePath: "/Applications"); p.allowedContentTypes = [.application]
            guard p.runModal() == .OK, let u = p.url, let id = Bundle(url: u)?.bundleIdentifier else { return }
            if AXPolicy.forbiddenBundles.contains(id) { message = "\(id) handles security or system control and cannot be automated."; return }
            if !list.wrappedValue.contains(id) { list.wrappedValue.append(id); UserDefaults.standard.set(list.wrappedValue, forKey: key) }
        }
    }
}
