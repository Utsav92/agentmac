import Observation
import SwiftUI

@MainActor @Observable
final class VoiceController {
    private(set) var recording = false
    private(set) var transcribing = false
    var modelDirectory: (String) -> URL? {
        get { speech.modelDirectory }
        set { speech.modelDirectory = newValue }
    }
    private(set) var levels: [Float] = Array(repeating: 0, count: 36)
    var error: String?
    let speaker = Speaker()
    private let speech = SpeechService()
    private var deliver: ((String) -> Void)?
    private var starting: Task<Void, Never>?

    /// Starts push-to-talk. The recognised text is handed back for the user to edit and send; it is never auto-run.
    func start(deliver: @escaping (String) -> Void) {
        if recording { finish(); return }
        guard !transcribing else { return }
        speaker.stop()   // voice interruption
        error = nil; self.deliver = deliver; recording = true
        starting = Task {
            do {
                try await speech.startRecognition(onUpdate: { [weak self] text, level in
                    guard let self, self.recording else { return }
                    if level > 0 { self.levels.removeFirst(); self.levels.append(level) }
                    if !text.isEmpty { self.deliver?(text) }
                }, onEnd: { [weak self] in self?.finish() })
                if Task.isCancelled || !recording { _ = speech.stopRecognition() }
            } catch {
                self.error = error.localizedDescription; recording = false
            }
        }
    }
    func finish() {
        if speech.usesWhisper {
            let deliver = deliver
            reset(); transcribing = true
            starting = Task {
                defer { transcribing = false }
                do {
                    let text = try await speech.finishWhisper()
                    if !Task.isCancelled, !text.isEmpty { deliver?(text) }
                } catch { self.error = error.localizedDescription }
            }
            return
        }
        let text = speech.stopRecognition()
        if !text.isEmpty { deliver?(text) }
        reset()
    }
    @discardableResult func cancel() -> Bool {
        let was = recording
        starting?.cancel()
        _ = speech.stopRecognition(); reset(); speaker.stop()
        return was
    }
    private func reset() { recording = false; deliver = nil; levels = Array(repeating: 0, count: 36) }
}

struct VoiceWaveform: View {
    var levels: [Float]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, l in
                Capsule().fill(Theme.gradient).frame(width: 3, height: 4 + CGFloat(l) * 28)
            }
        }
        .frame(height: 34).accessibilityLabel("Microphone level")
    }
}

#Preview { VoiceWaveform(levels: (0..<36).map { Float(abs(sin(Double($0)))) }).padding() }
