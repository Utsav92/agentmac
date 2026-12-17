import Foundation

enum ApplicationTools {
    static let all: [any AgentTool] = [authorizedApps, readTree, readFocused, openApp, activateApp, openFile, selectElement, activateControl, setText, shortcut]

    static func checkApp(_ a: ToolArguments) throws -> String {
        let id = try a.str("bundleID")
        try AXPolicy.check(id, approved: AXPolicy.authorizedApps(), blocked: AXPolicy.blockedApps())
        return id
    }

    static func checkLaunch(_ a: ToolArguments) throws -> String {
        let id = try a.str("bundleID")
        try AXPolicy.checkLaunch(id, blocked: AXPolicy.blockedApps())
        return id
    }

    static let authorizedApps = DocumentTools.read("getAuthorizedApplications", "List Authorized Applications", "List apps the user has authorized for automation.", input: [], output: ["text"], capabilities: [],
        run: { _, _ in
            let apps = AXPolicy.authorizedApps().sorted()
            return ToolOutput(summary: "\(apps.count) authorized apps", data: ["text": .string(apps.isEmpty ? "No applications are authorized." : apps.joined(separator: "\n"))])
        })

    static func tree(_ id: String, _ name: String) -> Tool {
        DocumentTools.read(id, name, "Read the accessibility tree of an authorized app's focused window. Secure fields are excluded.", input: [.req("bundleID")], output: ["text"], capabilities: [.accessibilityRead],
            check: { a, _ in _ = try checkApp(a) },
            run: { a, c in
                let s = try await c.services.accessibility.snapshot(bundleID: try checkApp(a))
                return ToolOutput(summary: "Read \(s.nodes.count) elements", data: ["text": .string(s.compact)])
            })
    }
    static let readTree = tree("readAccessibilityTree", "Read Accessibility Tree")
    static let readFocused = tree("readFocusedWindow", "Read Focused Window")

    static func act(_ id: String, _ name: String, _ summary: String, input: [ParamSpec], risk: RiskLevel, caps: [Capability],
                    preview: @escaping @Sendable (ToolArguments, ToolContext) throws -> ChangePreview,
                    run: @escaping @Sendable (ToolArguments, ToolContext) async throws -> ToolOutput,
                    verify: @escaping @Sendable (ToolArguments, ToolOutput, ToolContext) async throws -> Verification) -> Tool {
        Tool(spec: .init(id: id, name: name, summary: summary, category: .app, input: input, output: ["text"], capabilities: caps, risk: risk, timeout: 30, idempotent: false),
             previewer: { a, c in try preview(a, c) }, executor: run, verifier: verify)
    }

    static let openApp = act("openApplication", "Open Application", "Launch an application, after the user approves.", input: [.req("bundleID")], risk: .reversibleChange, caps: [.appLaunch],
        preview: { a, _ in ChangePreview(summary: "Open application", targetApp: try checkLaunch(a), consequences: "The application is launched.") },
        run: { a, c in let id = try checkLaunch(a); try await c.services.apps.open(bundleID: id); return ToolOutput(summary: "Opened \(id)") },
        verify: { a, _, c in
            let id = try a.str("bundleID")
            guard await c.services.apps.isRunning(bundleID: id) else { throw AgentError.verificationFailed("\(id) is not running") }
            return .ok("\(id) is running")
        })

    static let activateApp = act("activateApplication", "Activate Application", "Bring an application to the front, after the user approves.", input: [.req("bundleID")], risk: .reversibleChange, caps: [.appLaunch],
        preview: { a, _ in ChangePreview(summary: "Bring application to front", targetApp: try checkLaunch(a), consequences: "Window focus changes.") },
        run: { a, c in let id = try checkLaunch(a); try await c.services.apps.activate(bundleID: id); return ToolOutput(summary: "Activated \(id)") },
        verify: { a, _, c in
            let id = try a.str("bundleID"), front = await c.services.apps.frontmostBundleID()
            guard front == id else { throw AgentError.verificationFailed("the frontmost app is \(front ?? "unknown"), not \(id)") }
            return .ok("\(id) is frontmost")
        })

    static let openFile = act("openAuthorizedFile", "Open File", "Open an authorized file in its default application.", input: [.req("path")], risk: .reversibleChange, caps: [.folderRead, .appLaunch],
        preview: { a, c in
            let u = try FileTools.existing(c.scope.checkRead(try a.str("path")))
            let exec: Set<String> = ["app", "command", "sh", "tool", "scpt", "workflow", "pkg", "terminal", "py"]
            guard !exec.contains(u.pathExtension.lowercased()), !FileManager.default.isExecutableFile(atPath: u.path(percentEncoded: false)) || u.hasDirectoryPath else { throw AgentError.permissionDenied("AgentMac does not open executables or scripts.") }
            return ChangePreview(summary: "Open \(u.lastPathComponent)", destination: u.path(percentEncoded: false), consequences: "The file opens in its default application.")
        },
        run: { a, c in let u = try c.scope.checkRead(try a.str("path")); try await c.services.apps.open(file: u); return ToolOutput(summary: "Asked macOS to open \(u.lastPathComponent)") },
        verify: { _, _, _ in .init(status: .unverifiable, detail: "macOS accepted the open request; AgentMac cannot see whether the document finished loading.") })

    static let selectElement = DocumentTools.read("selectAccessibilityElement", "Find Accessibility Element", "Check that exactly one element with a given role and title exists in an authorized app.", input: [.req("bundleID"), .req("role"), .req("title")], output: ["text"], capabilities: [.accessibilityRead],
        check: { a, _ in _ = try checkApp(a) },
        run: { a, c in
            let s = try await c.services.accessibility.snapshot(bundleID: try checkApp(a))
            let role = try a.str("role"), title = try a.str("title")
            let m = s.nodes.filter { $0.role == role && $0.title == title }
            guard m.count == 1 else { throw AgentError.precondition("Expected one \(role) “\(title)”, found \(m.count).") }
            return ToolOutput(summary: "Found \(title)", data: ["text": .string(m[0].id)])
        })

    static let activateControl = act("activateApprovedControl", "Press Control", "Press one named control in an authorized application.", input: [.req("bundleID"), .req("role"), .req("title")], risk: .sensitiveChange, caps: [.accessibilityInteract],
        preview: { a, _ in
            let title = try a.str("title")
            return ChangePreview(summary: "Press “\(title)”", targetApp: try checkApp(a), items: [.init(before: try a.str("role"), after: "AXPress")], consequences: "The application decides what this control does. It may not be reversible.", reversible: false)
        },
        run: { a, c in
            let r = try await c.services.accessibility.press(bundleID: try checkApp(a), role: try a.str("role"), title: try a.str("title"))
            return ToolOutput(summary: "Pressed \(try a.str("title"))", data: ["changed": .bool(r.before != r.after)])
        },
        verify: { _, o, _ in
            o.data["changed"]?.bool == true ? .ok("The window's state changed after the press")
                : .init(status: .unverifiable, detail: "The press was delivered but no change was visible in the window. It was not retried.")
        })

    static let setText = act("setApprovedTextField", "Set Text Field", "Set the text of one non-secure field in an authorized application.", input: [.req("bundleID"), .req("role"), .req("title"), .req("text")], risk: .sensitiveChange, caps: [.accessibilityInteract],
        preview: { a, _ in
            let title = try a.str("title"), text = try a.str("text")
            if AXPolicy.isSecure(role: try a.str("role"), subrole: "", title: title) || SensitiveText.containsSecret(text) { throw AgentError.manualHandoff("AgentMac never types into credential fields. Please enter this yourself.") }
            return ChangePreview(summary: "Type into “\(title)”", targetApp: try checkApp(a), items: [.init(before: "(current value)", after: text)], consequences: "The field's current contents are replaced.", reversible: false)
        },
        run: { a, c in
            let v = try await c.services.accessibility.setText(bundleID: try checkApp(a), role: try a.str("role"), title: try a.str("title"), text: try a.str("text"))
            return ToolOutput(summary: "Set text", data: ["value": .string(v)])
        },
        verify: { a, o, _ in
            guard o.data["value"]?.string == (try a.str("text")) else { throw AgentError.verificationFailed("the field does not contain the approved text") }
            return .ok("Field contains the approved text")
        })

    static let shortcut = act("invokeSupportedAppIntent", "Run a Shortcut", "Ask the Shortcuts app to run one of the user's shortcuts by name.", input: [.req("name")], risk: .sensitiveChange, caps: [.externalNetwork],
        preview: { a, _ in ChangePreview(summary: "Run shortcut “\(try a.str("name"))”", targetApp: "Shortcuts", consequences: "A shortcut can do anything you built it to do, including sending data off this Mac.", reversible: false) },
        run: { a, c in try await c.services.apps.runShortcut(named: try a.str("name")); return ToolOutput(summary: "Sent run request to Shortcuts") },
        verify: { _, _, _ in .init(status: .unverifiable, detail: "Shortcuts accepted the request. AgentMac cannot observe the shortcut's result.") })
}
