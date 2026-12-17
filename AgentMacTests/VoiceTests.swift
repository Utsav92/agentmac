import Testing
@testable import AgentMac

@MainActor @Suite struct VoiceTests {
    @Test func noMicrophoneIsAnErrorNotACrash() async {
        let s = SpeechService()
        s.hasMicrophone = { false }
        await #expect(throws: AgentError.self) {
            try await s.startRecognition(onUpdate: { _, _ in }, onEnd: {})
        }
    }
}
