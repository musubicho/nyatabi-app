import Foundation
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func run(_ store: LedgerStore, text: String = "hi") throws -> (conversation: EntityID, run: EntityID) {
    let (ledger, _) = try store.createLedger(name: "Okinawa", currency: "JPY", myName: "me")
    let conversation = try store.openConversation(ledgerId: ledger.id).id
    return (conversation, try store.beginAgentRun(conversationId: conversation, text: text).run.id)
}

private func record(_ store: LedgerStore, _ runId: EntityID, cold: Bool = false, cost: Double? = 0.0123456, ttft: Int? = 200, duration: Int? = 1200,
                    input: Int = 100, cacheRead: Int = 900, output: Int = 150) throws {
    try store.recordUsage(runId: runId, kind: "chat", input: input, cacheRead: cacheRead, cacheWrite: 0, output: output,
                          requestInput: input, requestCacheRead: cacheRead, requestCacheWrite: 0, searches: 0, cold: cold,
                          costUSD: cost, ttftMs: ttft, durationMs: duration)
}

@Test func usageRowsFetchByRunAndConversationAndRoundTripValues() throws {
    let store = try LedgerStore.inMemory()
    let first = try run(store)
    try record(store, first.run)
    try record(store, first.run, cost: nil, ttft: nil, duration: nil)
    let rows = try store.usage(conversationId: first.conversation)
    #expect(rows.count == 2)
    #expect(try store.usage(runId: first.run) == rows)
    #expect(rows[0].costMicros == 12346 && rows[0].ttftMs == 200 && rows[0].durationMs == 1200 && rows[0].runId == first.run.description)
    #expect(rows[1].costMicros == nil && rows[1].ttftMs == nil && rows[1].durationMs == nil)
    #expect(try store.usage(conversationId: EntityID()).isEmpty)
}

@Test func usageIsLocalOnlyAndGoesAwayWithItsRun() throws {
    let store = try LedgerStore.inMemory()
    let first = try run(store)
    let before = try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM action") }
    try record(store, first.run)
    #expect(try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM action") } == before)
    try store.writer.write { try $0.execute(sql: "DELETE FROM conversation WHERE id = ?", arguments: [first.conversation.description]) }
    #expect(try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM usage") } == 0)
}

private func row(_ run: String?, kind: String = "chat", input: Int = 100, cacheRead: Int = 900, output: Int = 100, cold: Bool = false,
                 cost: Int? = 1000, ttft: Int? = 200, duration: Int? = 1200, at: TimeInterval = 100) -> UsageRow {
    UsageRow(runId: run, kind: kind, input: input, cacheRead: cacheRead, cacheWrite: 0, output: output, requestInput: input,
             requestCacheRead: cacheRead, requestCacheWrite: 0, searches: 0, cold: cold, costMicros: cost, ttftMs: ttft,
             durationMs: duration, createdAt: Date(timeIntervalSince1970: at))
}

@Test func aReplyAggregatesItsRequests() throws {
    let rows = [row("a", input: 1000, cacheRead: 0, cold: true, cost: nil, ttft: 400, duration: 2400, at: 100),
                row("a", input: 100, cacheRead: 900, output: 300, cost: 2000, ttft: 100, duration: 1100, at: 105),
                row("b", at: 200)]
    let replies = UsageReply.group(rows)
    #expect(replies.map(\.runId) == ["a", "b"])
    let a = replies[0]
    #expect(a.cold && a.costMicros == 2000)
    #expect(a.hitRate == 900.0 / 2000.0)
    #expect(a.startedAt == Date(timeIntervalSince1970: 100 - 2.4) && a.endedAt == Date(timeIntervalSince1970: 105))
    #expect(abs((a.elapsed ?? 0) - 7.4) < 1e-3)
    #expect(abs((a.outputSpeed ?? 0) - 400.0 / 3.0) < 1e-6)
    #expect(UsageReply(rows: [row("c", cost: nil), row("c", cost: nil)]).costMicros == nil)
    #expect(UsageReply(rows: [row("c", ttft: nil, duration: nil)]).outputSpeed == nil)
    #expect(UsageReply(rows: [row("c", ttft: nil, duration: nil)]).elapsed == nil)
}

@Test func conversationStatsUsePercentilesAndSteadyHitRate() throws {
    let rows = [row("a", input: 1000, cacheRead: 0, cold: true, duration: 1200, at: 10),
                row("b", duration: 1200, at: 20), row("c", duration: 2200, at: 30)]
    let stats = UsageStats(rows: rows)
    #expect(stats.coldCount == 1)
    #expect(stats.steadyHitRate == 0.9)
    #expect(stats.hitRate == 1800.0 / 3000.0)
    #expect(stats.costMicros == 3000)
    #expect(stats.speedP50 == 100)
    #expect(stats.ttftP50 == 200)
    #expect(UsageMath.percentile([1, 2, 3, 4], 0.9) == 3.7)
    #expect(UsageMath.percentile([], 0.5) == nil)
}

@Test func aCloudReplyIgnoresMemoryRowsExceptForCost() throws {
    let rows = [row("a", kind: "jev", input: 3000, cacheRead: 0, output: 0, cost: nil, ttft: nil, duration: nil, at: 100),
                row("a", kind: "turn", input: 1000, cacheRead: 0, cold: true, cost: 2000, ttft: 400, duration: 2400, at: 103),
                row("a", kind: "turn", input: 100, cacheRead: 900, output: 300, cost: 1000, ttft: 100, duration: 1100, at: 105),
                row("a", kind: "memory", input: 5000, cacheRead: 0, output: 50, cost: 500, ttft: 300, duration: 900, at: 160)]
    let reply = UsageReply(rows: rows)
    #expect(reply.cold && reply.ttftMs == 400)
    #expect(abs((reply.elapsed ?? 0) - 4.4) < 1e-3)
    #expect(reply.hitRate == 900.0 / 2000.0)
    #expect(abs((reply.outputSpeed ?? 0) - 400.0 / 3.0) < 1e-6)
    #expect(reply.costMicros == 3500)
    let stats = UsageStats(rows: rows)
    #expect(stats.hitRate == 900.0 / 2000.0 && stats.steadyHitRate == 0.9 && stats.coldCount == 1 && stats.costMicros == 3500)
}

@Test func clearUsageDropsRowsAndPrompts() throws {
    let store = try LedgerStore.inMemory()
    let first = try run(store)
    try store.recordUsage(runId: first.run, kind: "turn", input: 1, cacheRead: 0, cacheWrite: 0, output: 1, requestInput: 1,
                          requestCacheRead: 0, requestCacheWrite: 0, searches: 0, cold: false, costUSD: nil, ttftMs: nil,
                          durationMs: nil, prompt: "{}", response: "[]")
    #expect(try store.usage(runId: first.run).map(\.prompt) == ["{}"])
    #expect(try store.usage(runId: first.run).map(\.response) == ["[]"])
    try store.clearUsage()
    #expect(try store.usage(runId: first.run).isEmpty)
}
