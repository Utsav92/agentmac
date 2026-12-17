import Foundation
import Testing
@testable import AgentMac

@Suite struct DownloadRetryTests {
    actor Counter { var n = 0; func next() -> Int { n += 1; return n } }

    @Test func survivesDroppedConnections() async throws {
        let c = Counter()
        let v = try await ModelDownloader.withRetries(baseDelay: .milliseconds(1)) {
            if await c.next() < 4 { throw URLError(.networkConnectionLost) }
            return 42
        }
        #expect(v == 42)
        #expect(await c.n == 4)
    }
    @Test func givesUpAfterTheLastAttempt() async {
        let c = Counter()
        await #expect(throws: URLError.self) {
            try await ModelDownloader.withRetries(attempts: 3, baseDelay: .milliseconds(1)) { () -> Int in _ = await c.next(); throw URLError(.timedOut) }
        }
        #expect(await c.n == 3)
    }
    @Test func pauseIsNotRetried() async {
        let c = Counter()
        await #expect(throws: URLError.self) {
            try await ModelDownloader.withRetries(baseDelay: .milliseconds(1)) { () -> Int in _ = await c.next(); throw URLError(.cancelled) }
        }
        #expect(await c.n == 1)
    }
}
