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

    nonisolated private static func recognizer() throws -> SFSpeechRecognizer {
        let id = UserDefaults.standard.string(forKey: SettingKey.speechLocale) ?? "en-US"
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: id)), r.isAvailable else { throw AgentError.unsupported("Speech recognition is not available for \(id).") }
        guard r.supportsOnDeviceRecognition else { throw AgentError.unsupported("On-device recognition is not installed for \(id). AgentMac does not send audio to a server. Add the language under System Settings → Keyboard → Dictation.") }
        return r
    }

    nonisolated static func requestPermissions() async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw AgentError.permissionDenied("Microphone access is off. Enable it in System Settings → Privacy & Security → Microphone.") }
        let status = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { @Sendable in c.resume(returning: $0) }
        }
        guard status == .authorized else { throw AgentError.permissionDenied("Speech recognition is off. Enable it in System Settings → Privacy & Security → Speech Recognition.") }
    }

    nonisolated private static func installTap(_ node: AVAudioInputNode, _ req: SFSpeechAudioBufferRecognitionRequest, level: @escaping @Sendable (Float) -> Void) {
        nonisolated(unsafe) let request = req
        node.installTap(onBus: 0, bufferSize: 1024, format: node.outputFormat(forBus: 0)) { @Sendable buffer, _ in
            request.append(buffer)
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
        try await Self.requestPermissions()
        let recognizer = try Self.recognizer()
        let engine = AVAudioEngine()
        if let uid = UserDefaults.standard.string(forKey: SettingKey.microphoneID), !uid.isEmpty, var device = AudioDevices.id(forUID: uid), let unit = engine.inputNode.audioUnit {
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &device, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true
        transcript = ""; heardSpeech = false; lastVoice = .now
        Self.installTap(engine.inputNode, req) { [weak self] level in
            Task { @MainActor in
                guard let self, self.engine != nil else { return }
                if level > 0.08 { self.lastVoice = .now; self.heardSpeech = true }   // energy-based voice activity detection
                onUpdate(self.transcript, level)
            }
        }
        engine.prepare()
        try engine.start()
        self.engine = engine; request = req
        task = Self.recognize(recognizer, req) { [weak self] text, _, _ in
            guard let text else { return }
            Task { @MainActor in
                guard let self, self.engine != nil else { return }
                self.transcript = text
                onUpdate(text, 0)
            }
        }
        watchdog = Task { [weak self] in
            let started = Date.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled else { return }
                let silence = Date.now.timeIntervalSince(self.lastVoice)
                if (self.heardSpeech && !self.transcript.isEmpty && silence > 1.8) || Date.now.timeIntervalSince(started) > 60 { onEnd(); return }
            }
        }
    }

    func stopRecognition() -> String {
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
