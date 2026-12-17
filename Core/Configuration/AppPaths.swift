import Foundation

struct AppPaths: Sendable {
    let root: URL
    var models: URL { root.appending(path: "Models", directoryHint: .isDirectory) }
    var database: URL { root.appending(path: "AgentMac.store") }
    var index: URL { root.appending(path: "Index.sqlite") }

    static func standard() -> AppPaths {
        let env = ProcessInfo.processInfo.environment
        let root = env["AGENTMAC_DATA_DIR"].map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? URL.applicationSupportDirectory.appending(path: "AgentMac", directoryHint: .isDirectory)
        return AppPaths(root: root)
    }
    func prepare() throws {
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
    }
}
