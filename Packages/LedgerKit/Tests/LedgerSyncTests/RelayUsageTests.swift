import Foundation
import LedgerDomain
@testable import LedgerSync
import Testing

@Test func sandboxThrowsOnEveryCallWithoutAnyRequest() async throws {
    let relay = FakeRelay()
    let client = RelayClient(baseURL: relay.baseURL, actorId: EntityID(), defaults: UserDefaults(suiteName: EntityID().description)!, session: relay.session, isSandbox: true)
    let ledger = EntityID()
    await #expect(throws: RelayError.sandbox) { try await client.ensureLedger(ledger) }
    await #expect(throws: RelayError.sandbox) { try await client.pull(ledgerId: ledger, after: 0, limit: 1) }
    await #expect(throws: RelayError.sandbox) { try await client.account() }
    await #expect(throws: RelayError.sandbox) { try await client.signIn(appleIdToken: "t", nonce: "n") }
    await #expect(throws: RelayError.sandbox) { try await client.billingStatus(sessionToken: "s") }
    await #expect(throws: RelayError.sandbox) { try await client.geocode(name: "x", address: nil, area: nil) }
    await #expect(throws: RelayError.sandbox) { try await client.conversationUsage(sessionToken: "s", conversationId: "1") }
    await #expect(throws: RelayError.sandbox) { try await client.usageSummary(sessionToken: "s") }
    await #expect(throws: RelayError.sandbox) { try await client.eventsRequest() }
    #expect(throws: RelayError.sandbox) { try client.agentSocketRequest(sessionToken: "s") }
    await client.endSession("s")
    #expect(relay.withState { $0.requests }.isEmpty)
}

@Test func decodesCloudUsageRowsAndSummary() throws {
    let rows = try JSONDecoder().decode([CloudUsageRow].self, from: Data(#"""
    [{"runId":"r1","kind":"chat","input":1,"cacheRead":2,"cacheWrite":3,"output":4,"requestInput":5,"requestCacheRead":6,"requestCacheWrite":7,"searches":0,"cold":true,"costMicros":900,"ttftMs":null,"durationMs":1500,"createdAt":"2026-10-03T12:00:00.250Z"}]
    """#.utf8)).map(\.row)
    #expect(rows.count == 1 && rows[0].cold && rows[0].costMicros == 900 && rows[0].ttftMs == nil && rows[0].durationMs == 1500)
    #expect(rows[0].createdAt == Date(timeIntervalSince1970: 1_791_028_800.25))
    let summary = try JSONDecoder().decode(UsageSummary.self, from: Data(#"""
    {"windows":{"1h":{"all":{"calls":2,"input":1,"cacheRead":2,"cacheWrite":0,"output":3,"hitRate":0.5,"steadyHitRate":null,"medianHitRate":0.4,"searches":0,"searchCalls":0,"searchTokens":0,"costMicros":50,"ttftP50":200,"speedP50":150}}},
     "quota":{"plan":"free","spentMicros":10,"budgetMicros":100,"resetsAt":1791028800000}}
    """#.utf8))
    #expect(summary.windows["1h"]?["all"]?.speedP50 == 150 && summary.windows["1h"]?["all"]?.steadyHitRate == nil)
    #expect(summary.quota.budgetMicros == 100 && summary.quota.resetsAtDate == Date(timeIntervalSince1970: 1_791_028_800))
}
