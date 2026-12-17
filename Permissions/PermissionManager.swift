import AVFoundation
import AppKit
import ApplicationServices
import Observation
import Speech
import SwiftData

enum SystemPermission: String, CaseIterable, Identifiable {
    case screenRecording = "Screen Recording", accessibility = "Accessibility", microphone = "Microphone", speech = "Speech Recognition"
    var id: String { rawValue }
    var status: String {
        func describe(_ s: AVAuthorizationStatus) -> String {
            switch s {
            case .authorized: "Authorized"
            case .denied: "Denied"
            case .restricted: "Restricted"
            default: "Not requested"
            }
        }
        switch self {
        case .screenRecording: return CGPreflightScreenCaptureAccess() ? "Authorized" : "Not granted (the system window picker still works per selection)"
        case .accessibility: return AXIsProcessTrusted() ? "Authorized" : "Not granted"
        case .microphone: return describe(AVCaptureDevice.authorizationStatus(for: .audio))
        case .speech:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: return "Authorized"
            case .denied: return "Denied"
            case .restricted: return "Restricted"
            default: return "Not requested"
            }
        }
    }
    var why: String {
        switch self {
        case .screenRecording: "Needed by macOS to capture windows or displays you choose."
        case .accessibility: "Needed only to read or press controls in apps you have authorized."
        case .microphone: "Used only while push-to-talk is active."
        case .speech: "Converts push-to-talk audio to text on this Mac."
        }
    }
    func openSettings() {
        let pane = switch self {
        case .screenRecording: "Privacy_ScreenCapture"
        case .accessibility: "Privacy_Accessibility"
        case .microphone: "Privacy_Microphone"
        case .speech: "Privacy_SpeechRecognition"
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

/// Owns folder grants. Persistent grants are bookmarks in SwiftData; session grants live only in memory.
@MainActor @Observable
final class PermissionManager {
    struct Grant: Identifiable {
        var id: UUID
        var path: String
        var write: Bool
        var session: Bool
        var expires: Date?
    }
    private(set) var grants: [Grant] = []
    private var session: [Grant] = []
    private let context: ModelContext
    private let retriever: HybridRetriever
    private let memory: MemoryStore

    init(context: ModelContext, retriever: HybridRetriever, memory: MemoryStore) {
        self.context = context; self.retriever = retriever; self.memory = memory
        reload()
    }

    func reload() {
        let stored = (try? context.fetch(FetchDescriptor<PermissionGrant>())) ?? []
        let persistent = stored.filter(\.isActive).compactMap { g -> Grant? in
            var stale = false
            guard let b = g.bookmark, let url = try? URL(resolvingBookmarkData: b, bookmarkDataIsStale: &stale) else { return nil }
            return Grant(id: g.id, path: url.path(percentEncoded: false), write: g.capability == Capability.folderWrite.rawValue, session: false, expires: g.expirationDate)
        }
        session.removeAll { $0.expires.map { $0 <= .now } ?? false }
        grants = persistent + session
    }

    func grant(_ url: URL, write: Bool, sessionOnly: Bool, expires: Date?) throws {
        if sessionOnly { session.append(Grant(id: UUID(), path: url.path(percentEncoded: false), write: write, session: true, expires: expires)) }
        else {
            context.insert(PermissionGrant(capability: (write ? Capability.folderWrite : .folderRead).rawValue, resource: url.path(percentEncoded: false), bookmark: try url.bookmarkData(), scope: "persistent", expires: expires))
            try context.save()
        }
        reload()
    }

    /// Revoking access also removes what was derived from it: index entries and memories sourced there.
    func revoke(_ g: Grant) async {
        if g.session { session.removeAll { $0.id == g.id } }
        else {
            let id = g.id
            if let rec = try? context.fetch(FetchDescriptor<PermissionGrant>(predicate: #Predicate { $0.id == id })).first { rec.revokedAt = .now; try? context.save() }
        }
        reload()
        if !grants.contains(where: { $0.path == g.path }) {
            try? await retriever.remove(under: g.path)
            try? await memory.forget(sourceUnder: g.path)
        }
    }

    /// The scope for one request: standing grants plus what the user attached or picked for it.
    func scope(read: [URL], write: [URL]) -> ResourceScope {
        reload()
        return ResourceScope(readRoots: grants.map(\.path) + read.map { $0.path(percentEncoded: false) },
                             writeRoots: grants.filter(\.write).map(\.path) + write.map { $0.path(percentEncoded: false) })
    }

    static func approvedApps() -> [AppInfo] {
        AXPolicy.authorizedApps().compactMap { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { AppInfo(id: id, name: $0.deletingPathExtension().lastPathComponent) }
        }.sorted { $0.name < $1.name }
    }
}
