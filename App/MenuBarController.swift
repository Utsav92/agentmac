import SwiftUI

struct MenuBarContent: View {
    let app: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Open AgentMac") { go(app.section) }
        Divider()
        Button("Ask About Screen") { go(.screen) }
        Button("Start Skydive") { app.startSkydive() }
        Button("Start Voice Command") { go(.chat); app.startVoice() }
        Button("Analyze Selected Files") { go(.chat); app.pickAttachments() }
        Divider()
        if let t = app.task {
            Text("Active: \(t.goal)")
            Button(t.paused ? "Resume Agent" : "Pause Agent") { app.togglePause() }
        } else { Text("No active workflow") }
        Button("Cancel Current Task") { app.stopEverything() }.disabled(!app.busy && app.task == nil)
        Divider()
        Text("Model: \(app.models.statusLine)")
        Text("Memory: \(ResourceMonitor.memoryLine())")
        Divider()
        Button("Settings…") { go(.settings) }
        Button("Quit AgentMac") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
    private func go(_ s: AppSection) {
        app.section = s
        openWindow(id: "main"); NSApp.activate()
    }
}
