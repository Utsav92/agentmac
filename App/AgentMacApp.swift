import SwiftUI

@main
struct AgentMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app: AppModel?
    @State private var startupError: String?
    @AppStorage(SettingKey.showMenuBar) private var showMenuBar = true
    @AppStorage(SettingKey.appearance) private var appearance = "system"

    init() {
        SettingKey.register()
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        do {
            let env = ProcessInfo.processInfo.environment
            // An isolated data directory (demo mode, UI tests) never touches the real Keychain item.
            let keys: any KeyProvider = env["AGENTMAC_DATA_DIR"] == nil ? KeychainKeyProvider() : KeychainKeyProvider(service: "dev.agentmac.memory-key.isolated")
            _app = State(initialValue: AppModel(deps: try DependencyContainer(keys: keys)))
        } catch { _startupError = State(initialValue: error.localizedDescription) }
    }

    /// MenuBarExtra writes its insertion state back on every scene update; binding it straight to
    /// @AppStorage turns that into an infinite update loop, so unchanged writes are dropped.
    private var menuBarInserted: Binding<Bool> {
        Binding(get: { showMenuBar }, set: { if $0 != showMenuBar { showMenuBar = $0 } })
    }

    var body: some Scene {
        Window("AgentMac", id: "main") {
            Group {
                if let app {
                    MainRoot(app: app)
                        #if DEBUG
                        .task { await LayoutSmoke.runIfRequested(app) }
                        .task { await SkydiveSelfTest.runIfRequested(app) }
                        #endif
                } else if let startupError {
                    ContentUnavailableView("AgentMac could not start", systemImage: "exclamationmark.triangle", description: Text(startupError))
                } else { Text("Test host") }
            }
            .frame(minWidth: 980, minHeight: 620)
            .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
            .tint(Theme.accent)
        }
        .defaultSize(width: 1280, height: 800)

        MenuBarExtra("AgentMac", systemImage: app?.task != nil || app?.busy == true ? "sparkles.rectangle.stack.fill" : "sparkles", isInserted: menuBarInserted) {
            if let app { MenuBarContent(app: app) }
        }
    }
}

private struct MainRoot: View {
    let app: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        WorkspaceView(app: app)
            .modelContainer(app.deps.container)
            .task {
                WindowManager.shared.openMainWindow = { openWindow(id: "main") }
                WindowManager.shared.attach(app)
            }
    }
}
