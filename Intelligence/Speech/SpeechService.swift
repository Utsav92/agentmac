@preconcurrency import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation
import Speech

/// Push-to-talk recognition. Audio is captured only between start and stop, and recognised on-device or not at all.
@MainActor
final class SpeechService: SpeechRecognitionProvider {
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var watchdog: Task<Void, Never>?
    private var transcript = ""
    private var lastVoice = Date.now
    private var heardSpeech = false
    /// Set while recording for Whisper. The file lives in the temp directory and is deleted as soon as it is transcribed or cancelled.
    private var recording: (url: URL, modelDirectory: URL)?
    /// Returns the directory of an installed speech model, or nil.
    var modelDirectory: (String) -> URL? = { _ in nil }
    var usesWhisper: Bool { recording != nil }
    var hasMicrophone: () -> Bool = { !AudioDevices.inputs().isEmpty }
    static let noMicrophone = AgentError.precondition("This Mac doesn't have a microphone connected. Plug in a USB mic or webcam, or connect AirPods or another headset, then try again.")

    nonisolated private static func recognizer() throws -> SFSpeechRecognizer {
        let id = UserDefaults.standard.string(forKey: SettingKey.speechLocale) ?? "en-US"
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: id)), r.isAvailable else { throw AgentError.unsupported("Speech recognition is not available for \(id).") }
        guard r.supportsOnDeviceRecognition else { throw AgentError.unsupported("On-device recognition is not installed for \(id). AgentMac does not send audio to a server. Add the language under System Settings → Keyboard → Dictation.") }
        return r
    }

    nonisolated static func requestMicrophone() async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw AgentError.permissionDenied("Microphone access is off. Enable it in System Settings → Privacy & Security → Microphone.") }
    }

    nonisolated static func requestPermissions() async throws {
        try await requestMicrophone()
        let status = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { @Sendable in c.resume(returning: $0) }
        }
        guard status == .authorized else { throw AgentError.permissionDenied("Speech recognition is off. Enable it in System Settings → Privacy & Security → Speech Recognition.") }
    }

    nonisolated private static func installTap(_ node: AVAudioInputNode, level: @escaping @Sendable (Float) -> Void, sink: @escaping (AVAudioPCMBuffer) -> Void) {
        nonisolated(unsafe) let consume = sink
        node.installTap(onBus: 0, bufferSize: 1024, format: node.outputFormat(forBus: 0)) { @Sendable buffer, _ in
            consume(buffer)
            guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
            level(min(1, sqrt(sum / Float(buffer.frameLength)) * 8))
        }
    }
    nonisolated private static func recognize(_ r: SFSpeechRecognizer, _ req: SFSpeechRecognitionRequest, _ handler: @escaping @Sendable (String?, Bool, String?) -> Void) -> SFSpeechRecognitionTask {
        r.recognitionTask(with: req) { @Sendable result, error in
            handler(result?.bestTranscription.formattedString, result?.isFinal ?? false, error?.localizedDescription)
        }
    }

    func startRecognition(onUpdate: @escaping @MainActor (String, Float) -> Void, onEnd: @escaping @MainActor () -> Void) async throws {
        _ = stopRecognition()
        // First, before any permission prompt or audio call: AVAudioEngine raises an uncatchable exception without an input device.
        guard hasMicrophone() else { throw Self.noMicrophone }
        let choice = UserDefaults.standard.string(forKey: SettingKey.speechEngine) ?? "apple"
        var whisperDirectory: URL?
        var recognizer: SFSpeechRecognizer?
        if choice == "apple" {
            try await Self.requestPermissions()
            recognizer = try Self.recognizer()
        } else {
            guard let dir = modelDirectory(choice) else { throw AgentError.modelUnavailable("The selected Whisper model is not downloaded. Download it in Models, or switch to Apple recognition in Settings → Voice.") }
            try await WhisperTranscriber.preflight(dir)
            try await Self.requestMicrophone()
            whisperDirectory = dir
        }
        let engine = AVAudioEngine()
        if let uid = UserDefaults.standard.string(forKey: SettingKey.microphoneID), !uid.isEmpty, var device = AudioDevices.id(forUID: uid), let unit = engine.inputNode.audioUnit {
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        transcript = ""; heardSpeech = false; lastVoice = .now
        let level: @Sendable (Float) -> Void = { [weak self] level in
            Task { @MainActor in
                guard let self, self.engine != nil else { return }
                if level > 0.08 { self.lastVoice = .now; self.heardSpeech = true }   // energy-based voice activity detection
                onUpdate(self.transcript, level)
            }
        }
        // A device can be listed and still deliver no usable format (just unplugged, headset switching).
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Self.noMicrophone }
        var req: SFSpeechAudioBufferRecognitionRequest?
        if let whisperDirectory {
            let url = URL.temporaryDirectory.appending(path: "agentmac-voice-\(UUID().uuidString).caf")
            let file = try AVAudioFile(forWriting: url, settings: engine.inputNode.outputFormat(forBus: 0).settings)
            recording = (url, whisperDirectory)
            Self.installTap(engine.inputNode, level: level) { try? file.write(from: $0) }
        } else {
            let r = SFSpeechAudioBufferRecognitionRequest()
            r.requiresOnDeviceRecognition = true
            r.shouldReportPartialResults = true
            req = r
            nonisolated(unsafe) let target = r
            Self.installTap(engine.inputNode, level: level) { target.append($0) }
        }
        engine.prepare()
        do { try engine.start() } catch { _ = stopRecognition(); throw error }
        self.engine = engine; request = req
        if let recognizer, let req {
            task = Self.recognize(recognizer, req) { [weak self] text, _, _ in
                guard let text else { return }
                Task { @MainActor in
                    guard let self, self.engine != nil else { return }
                    self.transcript = text
                    onUpdate(text, 0)
                }
            }
        }
        watchdog = Task { [weak self] in
            let started = Date.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled else { return }
                let silence = Date.now.timeIntervalSince(self.lastVoice)
                if (self.heardSpeech && (self.usesWhisper || !self.transcript.isEmpty) && silence > 1.8) || Date.now.timeIntervalSince(started) > 60 { onEnd(); return }
            }
        }
    }

    /// Stops a Whisper recording and transcribes it. The audio file is deleted whether or not this succeeds.
    func finishWhisper() async throws -> String {
        guard let rec = recording else { return stopRecognition() }
        recording = nil
        _ = stopRecognition()
        defer { try? FileManager.default.removeItem(at: rec.url) }
        let locale = UserDefaults.standard.string(forKey: SettingKey.speechLocale) ?? "en-US"
        return try await WhisperTranscriber.shared.transcribe(rec.url, modelDirectory: rec.modelDirectory, locale: locale)
    }

    /// Stops capture. Any Whisper audio that has not been handed to `finishWhisper` is discarded.
    func stopRecognition() -> String {
        if let rec = recording { try? FileManager.default.removeItem(at: rec.url); recording = nil }
        watchdog?.cancel(); watchdog = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop(); engine = nil
        request?.endAudio(); request = nil
        task?.cancel(); task = nil
        return transcript
    }

    nonisolated func transcribeAudio(at url: URL) async throws -> String {
        let r = try Self.recognizer()
        let req = SFSpeechURLRecognitionRequest(url: url)
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = false
        final class Once: @unchecked Sendable { var done = false; let lock = NSLock()
            func claim() -> Bool { lock.withLock { if done { return false }; done = true; return true } } }
        let once = Once()
        return try await withCheckedThrowingContinuation { c in
            _ = Self.recognize(r, req) { text, final, error in
                if let error, once.claim() { c.resume(throwing: AgentError.failed(error)) }
                else if final, let text, once.claim() { c.resume(returning: text) }
            }
        }
    }
}

enum AudioDevices {
    struct Device: Identifiable, Hashable { var id: String; var name: String }
    static func inputs() -> [Device] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices.map { Device(id: $0.uniqueID, name: $0.localizedName) }
    }
    static func id(forUID uid: String) -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var cf = uid as CFString
        let rc = withUnsafeMutablePointer(to: &cf) { AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, UInt32(MemoryLayout<CFString>.size), $0, &size, &device) }
        return rc == noErr && device != 0 ? device : nil
    }
}

@MainActor
final class Speaker: NSObject {
    private let synth = AVSpeechSynthesizer()
    func speak(_ text: String) {
        stop()
        let u = AVSpeechUtterance(string: text)
        let id = UserDefaults.standard.string(forKey: SettingKey.voiceID) ?? ""
        u.voice = id.isEmpty ? AVSpeechSynthesisVoice(language: UserDefaults.standard.string(forKey: SettingKey.speechLocale)) : AVSpeechSynthesisVoice(identifier: id)
        u.rate = Float(UserDefaults.standard.double(forKey: SettingKey.speechRate))
        synth.speak(u)
    }
    func stop() { synth.stopSpeaking(at: .immediate) }
}
