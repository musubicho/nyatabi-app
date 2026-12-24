import Foundation
import LedgerDomain
@testable import LedgerSync
import Synchronization
import Testing

@Test func reportsAnExpiredSessionTokenButNotARejectedDeviceToken() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let rejected = Mutex<[String]>([])
    client.onSessionRejected { token in rejected.withLock { $0.append(token) } }
    let session = try await client.signIn(appleIdToken: "alice", nonce: "nonce")
    _ = try await client.ensureLedger(EntityID(), shared: true)

    relay.revokeAllTokens()
    _ = try await client.ensureLedger(EntityID(), shared: true)
    #expect(rejected.withLock { $0 }.isEmpty)

    await client.endSession(session)
    await #expect(throws: RelayError.unauthorized) { try await client.billingStatus(sessionToken: session) }
    #expect(rejected.withLock { $0 } == [session])
}
