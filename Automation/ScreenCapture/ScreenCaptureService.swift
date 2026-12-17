import AppKit
import ScreenCaptureKit

struct ScreenSelection: Sendable {
    var image: ImageBox
    var label: String
    var capturedAt: Date
}

protocol ScreenSelectionProviding: Sendable {
    func current() async -> ScreenSelection?
}

/// Holds the capture the user most recently selected. Nothing is captured without going through the system picker.
actor ScreenSelectionStore: ScreenSelectionProviding {
    private var selection: ScreenSelection?
    func current() -> ScreenSelection? { selection }
    func set(_ s: ScreenSelection?) { selection = s }
}

enum CaptureMode: String, CaseIterable, Identifiable, Sendable {
    case window, application, display, region
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .window: "macwindow"
        case .application: "app.dashed"
        case .display: "display"
        case .region: "crop"
        }
    }
}

enum PixelMapper {
    /// Maps a normalised, top-left-origin rectangle to integral pixel coordinates.
    static func pixels(_ r: CGRect, width: Int, height: Int) -> CGRect {
        let c = r.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !c.isNull else { return .zero }
        return CGRect(x: c.minX * CGFloat(width), y: c.minY * CGFloat(height), width: c.width * CGFloat(width), height: c.height * CGFloat(height)).integral
    }
}

/// Wraps SCContentSharingPicker: the user chooses the window, app or display in Apple's own UI.
@MainActor
final class ScreenCaptureService: NSObject, SCContentSharingPickerObserver {
    private var continuation: CheckedContinuation<SCContentFilter?, any Error>?
    private(set) var isCapturing = false

    func capture(mode: CaptureMode) async throws -> ScreenSelection? {
        guard continuation == nil else { throw AgentError.precondition("A capture is already in progress.") }
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = switch mode {
        case .window: .singleWindow
        case .application: .singleApplication
        case .display, .region: .singleDisplay
        }
        config.excludedBundleIDs = [Bundle.main.bundleIdentifier ?? "dev.agentmac.AgentMac"]
        picker.defaultConfiguration = config
        picker.add(self)
        picker.isActive = true
        isCapturing = true
        defer { picker.remove(self); picker.isActive = false; isCapturing = false }
        let filter = try await withCheckedThrowingContinuation { c in
            continuation = c
            picker.present()
        }
        guard let filter else { return nil }
        let sc = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        sc.width = Int(filter.contentRect.width * scale)
        sc.height = Int(filter.contentRect.height * scale)
        sc.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: sc)
        return ScreenSelection(image: ImageBox(image: image), label: "\(mode.title) capture, \(image.width)×\(image.height)", capturedAt: .now)
    }

    func cancel() { finish(nil) }
    private func finish(_ filter: SCContentFilter?, _ error: (any Error)? = nil) {
        nonisolated(unsafe) let f = filter
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume(returning: f) }
        continuation = nil
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        nonisolated(unsafe) let f = filter
        Task { @MainActor in self.finish(f) }
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in self.finish(nil) }
    }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        let e = error
        Task { @MainActor in self.finish(nil, e) }
    }
}
