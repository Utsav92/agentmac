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

    private func listen() -> (VoiceController, () -> [String]) {
        final class Box { var sent: [String] = []; var draft = "" }
        let box = Box(), v = VoiceController()
        v.speech.hasMicrophone = { false }   // never touches real audio
        v.start(deliver: { box.draft = $0 }, completion: { box.sent.append(box.draft) })
        return (v, { box.sent })
    }
    @Test func speechIsSentOnceWhenListeningEnds() {
        let (v, sent) = listen()
        v.speech.transcript = "open Safari"
        v.finish(); v.finish()
        #expect(sent() == ["open Safari"])
    }
    @Test func nothingHeardSendsNothing() {
        let (v, sent) = listen()
        v.finish()
        #expect(sent().isEmpty)
    }
    @Test func cancelSendsNothing() {
        let (v, sent) = listen()
        v.speech.transcript = "open Safari"
        v.cancel(); v.finish()
        #expect(sent().isEmpty)
    }
}
