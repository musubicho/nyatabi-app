import Foundation
@testable import LedgerSync
import Testing

@Test func readsTheBillingStatusAndRecordsATransaction() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let session = try await client.signIn(appleIdToken: "alice", nonce: "nonce")
    let free = try await client.billingStatus(sessionToken: session)
    #expect(free.plan == .free && free.percentUsed == 40)
    #expect(free.resetsAt == Date(timeIntervalSince1970: 1_792_000_000))
    #expect(free.appAccountToken.uuidString.lowercased().hasPrefix("7a1f3c2e"))
    #expect(free.images.remaining == 2)
    #expect(free.imageCredits == 100)
    #expect(try JSONDecoder().decode(BillingStatus.self, from: JSONEncoder().encode(free)) == free)
    let pro = try await client.recordTransaction(sessionToken: session, signedTransaction: "jws.alice")
    #expect(pro.plan == .pro)
    #expect(pro.proExpiresAt != nil && pro.images.remaining == 299)
    let bob = try await client.signIn(appleIdToken: "bob", nonce: "nonce")
    await #expect(throws: RelayError.rejected(409, "SUBSCRIPTION_OWNED")) {
        try await client.recordTransaction(sessionToken: bob, signedTransaction: "jws.alice")
    }
}
