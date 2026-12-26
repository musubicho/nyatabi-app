import Foundation
@testable import LedgerSync
import Synchronization
import Testing

private let report = FeedbackReport(
    clientId: "900000000000012", title: "Card said updated, place did not change",
    report: .init(happened: "Confirmed a plan-changes card", expected: "The place moves to No. 8 Waimao Road", actual: "The place stayed"),
    cards: [.init(id: "32480352512734278", kind: "planChanges", state: "accepted", createdAt: "2026-12-26T10:41:00Z", payload: #"{"changes":[]}"#)],
    env: ["appVersion": "1.4.0", "aiSource": "cloud", "model": nil], diagnostics: "maps.search failed")

@Test func sendsAFeedbackReportOncePerCard() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let session = try await client.signIn(appleIdToken: "alice", nonce: "nonce")
    #expect(try await client.sendFeedback(report, sessionToken: session).created)
    #expect(try await !client.sendFeedback(report, sessionToken: session).created)
    let sent = try #require(relay.withState { $0.feedback.first })
    #expect(relay.withState { $0.feedback.count } == 1)
    #expect(sent["user"] as? String == "alice" && sent["clientId"] as? String == "900000000000012" && sent["diagnostics"] as? String == "maps.search failed")
    #expect((sent["report"] as? [String: String])?["actual"] == "The place stayed")
    #expect((sent["cards"] as? [[String: Any]])?.first?["kind"] as? String == "planChanges")
    let env = try #require(sent["env"] as? [String: Any])
    #expect(env["appVersion"] as? String == "1.4.0" && env["model"] is NSNull)
}

@Test func theDailyFeedbackLimitIsItsOwnRefusalAndLeavesSyncRunning() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let paused = Mutex(false)
    client.onRateLimited { _ in paused.withLock { $0 = true } }
    let session = try await client.signIn(appleIdToken: "alice", nonce: "nonce")
    relay.withState { $0.feedbackLimitReached = true }
    await #expect(throws: RelayError.rejected(429, "FEEDBACK_LIMIT_REACHED")) { try await client.sendFeedback(report, sessionToken: session) }
    #expect(!paused.withLock { $0 })
}
