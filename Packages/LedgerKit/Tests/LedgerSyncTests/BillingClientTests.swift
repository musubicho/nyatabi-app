import Foundation
@testable import LedgerSync
import Testing

@Test func readsTheBillingStatusAndRecordsATransaction() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let session = try await client.signIn(appleIdToken: "alice", nonce: "nonce")
    let free = try await client.billingStatus(sessionToken: session)
    #expect(free.plan == .free && !free.subscribed && !free.lifetime && free.resetsAt == nil)
    #expect(free.points == BillingStatus.Points(available: 100, allowance: nil, gifted: 100, purchased: 0))
    #expect(free.appAccountToken.uuidString.lowercased().hasPrefix("7a1f3c2e"))
    #expect(free.storage == BillingStatus.Storage(used: 64_200_000, limit: 100_000_000))
    #expect(try JSONDecoder().decode(BillingStatus.self, from: JSONEncoder().encode(free)) == free)
    let pro = try await client.recordTransaction(sessionToken: session, signedTransaction: "jws.alice")
    #expect(pro.status.plan == .pro && pro.status.subscribed && !pro.sandboxPurchaseSkipped)
    #expect(pro.status.proExpiresAt != nil && pro.status.resetsAt == Date(timeIntervalSince1970: 1_792_000_000))
    #expect(pro.status.points.allowance == BillingStatus.Allowance(limit: 1500, used: 40, remaining: 1460, resetsAt: Date(timeIntervalSince1970: 1_792_000_000)))
    #expect(try JSONDecoder().decode(BillingStatus.self, from: JSONEncoder().encode(pro.status)) == pro.status)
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

@Test func nearbySearchPostsTheToolCallAndReturnsTheRawReply() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let session = try await client.signIn(appleIdToken: "alice", nonce: "nonce")
    let body = Data(#"{"conversationId":"C","runId":"R","toolCallId":"T","request":{"backend":"lite","query":"cafe"}}"#.utf8)
    let reply = try JSONSerialization.jsonObject(with: try await client.nearbySearch(sessionToken: session, body: body)) as? [String: Any]
    #expect(reply?["status"] as? String == "ok")
    #expect((reply?["echo"] as? [String: Any])?["toolCallId"] as? String == "T")
}
