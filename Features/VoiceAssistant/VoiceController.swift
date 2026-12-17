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
    let speech = SpeechService()
    private var deliver: ((String) -> Void)?
    private var completion: (() -> Void)?
    private var idle: (() -> Void)?
    private var starting: Task<Void, Never>?

    /// Starts listening. `deliver` receives the text as it is recognised; `completion` runs once, after the final text,
    /// when listening ends by silence or Done. It does not run after Cancel or if nothing was heard.
    func start(deliver: @escaping (String) -> Void, completion: @escaping () -> Void, idle: (() -> Void)? = nil) {
        if recording { finish(); return }
        guard !transcribing else { return }
        speaker.stop()   // voice interruption
        error = nil; self.deliver = deliver; self.completion = completion; self.idle = idle; recording = true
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
        let then = completion, nothing = idle
        if speech.usesWhisper {
            let deliver = deliver
            reset(); transcribing = true
            starting = Task {
                defer { transcribing = false }
                do {
                    let text = try await speech.finishWhisper()
                    if !Task.isCancelled { if text.isEmpty { nothing?() } else { deliver?(text); then?() } }
                } catch { self.error = error.localizedDescription }
            }
            return
        }
        let text = speech.stopRecognition()
        if !text.isEmpty { deliver?(text) }
        reset()
        if text.isEmpty { nothing?() } else { then?() }
    }
    @discardableResult func cancel() -> Bool {
        let was = recording
        starting?.cancel()
        _ = speech.stopRecognition(); reset(); speaker.stop()
        return was
    }
    private func reset() { recording = false; deliver = nil; completion = nil; idle = nil; levels = Array(repeating: 0, count: 36) }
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
