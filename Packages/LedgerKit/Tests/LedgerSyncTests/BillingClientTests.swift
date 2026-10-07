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
    #expect(free.chatCredits == 50 && free.chatDebt == 0)
    #expect(free.storage == BillingStatus.Storage(used: 64_200_000, limit: 100_000_000))
    #expect(try JSONDecoder().decode(BillingStatus.self, from: JSONEncoder().encode(free)) == free)
    let pro = try await client.recordTransaction(sessionToken: session, signedTransaction: "jws.alice")
    #expect(pro.status.plan == .pro && !pro.sandboxPurchaseSkipped)
    #expect(pro.status.proExpiresAt != nil && pro.status.images.remaining == 299)
    let bob = try await client.signIn(appleIdToken: "bob", nonce: "nonce")
    await #expect(throws: RelayError.rejected(409, "SUBSCRIPTION_OWNED")) {
        try await client.recordTransaction(sessionToken: bob, signedTransaction: "jws.alice")
    }
}

@Test func acknowledgesASandboxPurchaseWithoutChangingBillingStatus() async throws {
    let relay = FakeRelay()
    relay.sandboxPurchaseSkipped = true
    let client = makeClient(relay)
    let session = try await client.signIn(appleIdToken: "alice", nonce: "nonce")
    let before = try await client.billingStatus(sessionToken: session)
    let recorded = try await client.recordTransaction(sessionToken: session, signedTransaction: "jws.sandbox")
    #expect(recorded.sandboxPurchaseSkipped)
    #expect(recorded.status == before)
    #expect(try await client.billingStatus(sessionToken: session) == before)
    relay.sandboxPurchaseSkipped = false
    let applied = try await client.recordTransaction(sessionToken: session, signedTransaction: "jws.allowed")
    #expect(!applied.sandboxPurchaseSkipped && applied.status.plan == .pro)
}
