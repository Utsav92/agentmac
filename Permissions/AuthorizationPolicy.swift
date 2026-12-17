import Foundation

enum RiskLevel: Int, Codable, Comparable, Sendable, CaseIterable {
    case informational = 0, scopedRead = 1, reversibleChange = 2, sensitiveChange = 3
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    var title: String {
        switch self {
        case .informational: "Informational"
        case .scopedRead: "Scoped read"
        case .reversibleChange: "Reversible change"
        case .sensitiveChange: "Sensitive change"
        }
    }
    var requiresApproval: Bool { self >= .reversibleChange }
}

enum Capability: String, Codable, CaseIterable, Sendable {
    case screenCapture, microphone, speechRecognition, accessibilityRead, accessibilityInteract
    case folderRead, folderWrite, documentCreation, appLaunch, modelDownload, externalNetwork
    var title: String {
        switch self {
        case .screenCapture: "Selected screen & window capture"
        case .microphone: "Microphone"
        case .speechRecognition: "Speech recognition"
        case .accessibilityRead: "Accessibility reading"
        case .accessibilityInteract: "Accessibility interaction"
        case .folderRead: "Selected folder reading"
        case .folderWrite: "Selected folder writing"
        case .documentCreation: "Document creation"
        case .appLaunch: "Application launching"
        case .modelDownload: "Model downloads"
        case .externalNetwork: "External services (Shortcuts)"
        }
    }
}
