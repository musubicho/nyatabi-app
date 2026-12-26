import Foundation
import LedgerPersistence
@testable import LedgerSync
import Synchronization
import Testing

@Test func everyRefusalKeepsTheServerCodeAndReachesTheInterceptor() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let seen = Mutex<[String]>([])
    client.onRefusal { refusal in seen.withLock { $0.append(refusal.code) } }
    let refusals = [(403, "AI_CONSENT_REQUIRED"), (403, "NOT_OWNER"), (409, "AGENT_BUSY"), (503, "INTERNAL_ERROR"), (422, "A_CODE_THIS_BUILD_NEVER_SAW")]
    for (status, code) in refusals {
        relay.withState { $0.forcedRefusal = (status, code) }
        do {
            _ = try await client.billingStatus(sessionToken: "test")
            Issue.record("\(code) was not refused")
        } catch let error as RelayError {
            #expect(error.serverCode == code)
            #expect((error as NSError).userInfo[ServerErrorCode.userInfoKey] as? String == code)
            #expect(NetworkFailure.message(error).hasSuffix(ServerErrorCode.codeLine(code)))
            if let known = ServerErrorCode(rawValue: code) { #expect(error.localizedDescription == known.message) }
        }
    }
    #expect(seen.withLock { $0 } == refusals.map(\.1))
}

@Test func aStaleSessionIsReportedLikeAnExpiredOne() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let rejected = Mutex<[String]>([])
    client.onSessionRejected { token in rejected.withLock { $0.append(token) } }
    for code in ["SESSION_STALE", "DEVICE_UNBOUND"] {
        relay.withState { $0.forcedRefusal = (403, code) }
        await #expect(throws: RelayError.self) { try await client.billingStatus(sessionToken: code) }
    }
    #expect(rejected.withLock { $0 } == ["SESSION_STALE", "DEVICE_UNBOUND"])
}

@Test func groupRefusalsReadFromTheCatalog() {
    let error = GroupSyncError.rejected("POLL_CLOSED")
    #expect(error.serverCode == "POLL_CLOSED")
    #expect(error.localizedDescription == ServerErrorCode.pollClosed.message)
    #expect((error as NSError).userInfo[ServerErrorCode.userInfoKey] as? String == "POLL_CLOSED")
}
