// A tiny app with known controls, used as the target for accessibility automation tests.
import AppKit
@MainActor final class Controller: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let status = NSTextField(labelWithString: "Ready")
    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 360, height: 220), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "AgentMac Fixture"
        let export = NSButton(title: "Export", target: self, action: #selector(doExport))
        let name = NSTextField(string: "")
        name.setAccessibilityLabel("Name"); name.placeholderString = "Name"
        let secret = NSSecureTextField(string: "do-not-read")
        secret.setAccessibilityLabel("Vault")
        let stack = NSStackView(views: [status, export, name, secret])
        stack.orientation = .vertical; stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        window.contentView = stack
        window.makeKeyAndOrderFront(nil)
    }
    @objc func doExport() { status.stringValue = "Exported" }
}
let app = NSApplication.shared
let c = Controller()
app.delegate = c
app.setActivationPolicy(.regular)
app.run()
