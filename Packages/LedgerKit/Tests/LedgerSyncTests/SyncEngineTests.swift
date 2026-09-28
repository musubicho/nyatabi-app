import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

private struct Device {
    let store: LedgerStore
    let client: RelayClient
    let engine: SyncEngine

    init(_ relay: FakeRelay, pageSize: Int = 500) throws {
        let actor = UUID()
        store = try LedgerStore.inMemory(actorId: actor)
        client = makeClient(relay, actorId: actor)
        engine = SyncEngine(store: store, client: client, pageSize: pageSize)
    }
}

private func draft(_ ledgerId: UUID, payer: UUID, merchant: String) -> ExpenseDraft {
    ExpenseDraft(ledgerId: ledgerId, merchant: merchant, occurredAt: Date(), currency: "JPY",
                 lines: [LineDraft(name: "x", amountMinor: 1200, consumers: [ConsumerDraft(payer)])],
                 payments: [PaymentDraft(payer, amountMinor: 1200)])
}

private func merchants(_ store: LedgerStore) throws -> [String] {
    try store.writer.read { try String.fetchAll($0, sql: "SELECT merchant FROM expense WHERE deletedAt IS NULL ORDER BY merchant") }
}

private func sharedPair(_ relay: FakeRelay, pageSize: Int = 500) async throws -> (Device, Device, UUID, Participant) {
    let a = try Device(relay, pageSize: pageSize)
    let b = try Device(relay, pageSize: pageSize)
    let (ledger, me) = try a.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try a.store.createExpense(draft(ledger.id, payer: me.id, merchant: "晚饭"))
    try await a.engine.share(ledgerId: ledger.id)
    let invite = try await a.client.createInvite(ledgerId: ledger.id, kind: .link)
    #expect(try await b.engine.join(token: invite.token) == ledger.id)
    return (a, b, ledger.id, me)
}

@Test func sharedLedgerConvergesBothWays() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    #expect(try merchants(b.store) == ["晚饭"])
    #expect(try b.store.syncLedgers().map(\.ledgerId) == [ledgerId])

    let neko = try b.store.claimAsNew(ledgerId: ledgerId, name: "neko")
    try b.store.createExpense(draft(ledgerId, payer: neko.id, merchant: "冰淇淋"))
    try await b.engine.sync(ledgerId: ledgerId)
    try await a.engine.sync(ledgerId: ledgerId)
    #expect(try merchants(a.store) == ["冰淇淋", "晚饭"])
    #expect(try a.store.pendingActions(ledgerId: ledgerId, limit: 500).isEmpty)
    _ = me
}

@Test func writesMadeOfflineArriveAfterReconnecting() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    relay.withState { $0.offline = true }
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    await #expect(throws: RelayError.offline) { try await a.engine.sync(ledgerId: ledgerId) }
    relay.withState { $0.offline = false }
    try await a.engine.sync(ledgerId: ledgerId)
    try await b.engine.sync(ledgerId: ledgerId)
    #expect(try merchants(b.store) == ["便利店", "晚饭"])
}

@Test func removedMemberTurnsReadOnly() async throws {
    let relay = FakeRelay()
    let (_, b, ledgerId, me) = try await sharedPair(relay)
    relay.remove(device: b.store.actorId, from: ledgerId)
    try await b.engine.sync(ledgerId: ledgerId)
    #expect(try b.store.syncLedgers().first?.state == .removed)
    #expect(throws: SyncWriteError.ledgerReadOnly) { try b.store.createExpense(draft(ledgerId, payer: me.id, merchant: "x")) }
}

@Test func rejectedActionIsIsolatedAndTheRestStillUpload() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    for name in ["一", "二", "三", "四"] { try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: name)) }
    let pending = try a.store.pendingActions(ledgerId: ledgerId, limit: 500)
    relay.withState { $0.rejectedIds = [pending[2].id] }
    try await a.engine.sync(ledgerId: ledgerId)
    #expect(try a.store.rejectedActionCount() == 1)
    #expect(try a.store.pendingActions(ledgerId: ledgerId, limit: 500).isEmpty)
    try await b.engine.sync(ledgerId: ledgerId)
    #expect(try merchants(b.store).count == 4)
}

@Test func deferredActionHoldsTheCursorBack() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, _) = try await sharedPair(relay)
    let before = try #require(try b.store.syncLedgers().first?.cursor)
    let payload = try #require(try await a.store.writer.read { try SyncAction.filter(Column("entity") == "ledger").fetchOne($0)?.payload })
    let future = SyncAction(id: HLC(physicalMs: 9_999_999_999_999, counter: 0, deviceId: a.store.actorId).id, ledgerId: ledgerId,
                            entity: .ledger, entityId: ledgerId, payload: payload, actorId: a.store.actorId, serverSeq: nil)
    _ = try await a.client.push(ledgerId: ledgerId, actions: [future])
    try await b.engine.sync(ledgerId: ledgerId)
    #expect(try b.store.syncLedgers().first?.cursor == before)
}

@Test func eventStreamParsesSeqAndRemovedEvents() {
    var parser = SyncEventParser()
    let lines = ["event: seq", #"data: {"ledgerId":"8d6a3f5e-0b1c-4a7e-9d2f-1e2d3c4b5a69","seq":7}"#, "", "event: ping", "data: {}", "",
                 "event: removed", #"data: {"ledgerId":"8d6a3f5e-0b1c-4a7e-9d2f-1e2d3c4b5a69"}"#]
    let events = lines.compactMap { parser.feed($0) }
    let id = UUID(uuidString: "8d6a3f5e-0b1c-4a7e-9d2f-1e2d3c4b5a69")!
    #expect(events == [.seq(ledgerId: id, seq: 7), .removed(ledgerId: id)])
}


@Test func unexpectedClientErrorsRetryInsteadOfRejecting() async throws {
    let relay = FakeRelay()
    let (a, _, ledgerId, me) = try await sharedPair(relay)
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    relay.withState { $0.forcedPushStatus = 404 }
    await #expect(throws: (any Error).self) { try await a.engine.sync(ledgerId: ledgerId) }
    #expect(try a.store.rejectedActionCount() == 0)
    #expect(try a.store.pendingActions(ledgerId: ledgerId, limit: 500).count == 1)
}

@Test func deferredActionDoesNotHideLaterPages() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay, pageSize: 2)
    let before = try #require(try b.store.syncLedgers().first?.cursor)
    let payload = try #require(try await a.store.writer.read { try SyncAction.filter(Column("entity") == "ledger").fetchOne($0)?.payload })
    _ = try await a.client.push(ledgerId: ledgerId, actions: [SyncAction(id: HLC(physicalMs: 9_999_999_999_999, counter: 0, deviceId: a.store.actorId).id,
                                                                         ledgerId: ledgerId, entity: .ledger, entityId: ledgerId, payload: payload,
                                                                         actorId: a.store.actorId, serverSeq: nil)])
    for name in ["一", "二", "三", "四", "五"] { try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: name)) }
    try await a.engine.sync(ledgerId: ledgerId)
    try await b.engine.sync(ledgerId: ledgerId)
    #expect(try merchants(b.store).count == 6)
    #expect(try b.store.syncLedgers().first?.cursor == before)
}

@Test func rejoiningAfterDiscardRestoresTheLedgerInsteadOfDeletingIt() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, _) = try await sharedPair(relay)
    relay.remove(device: b.store.actorId, from: ledgerId)
    try await b.engine.sync(ledgerId: ledgerId)
    try b.store.discardLocalCopy(ledgerId: ledgerId)
    let invite = try await a.client.createInvite(ledgerId: ledgerId, kind: .link)
    _ = try await b.engine.join(token: invite.token)
    #expect(try await b.store.writer.read { try Ledger.fetchOne($0, key: ledgerId.uuidString)?.deletedAt } == nil)
    try b.store.setRates(ledgerId: ledgerId, ["USD": 150], source: .manual)
    try await b.engine.sync(ledgerId: ledgerId)
    try await a.engine.sync(ledgerId: ledgerId)
    #expect(try await a.store.writer.read { try Ledger.fetchOne($0, key: ledgerId.uuidString)?.deletedAt } == nil)
}

@Test func concurrentRequestsAfterTokenLossRegisterOnce() async throws {
    let relay = FakeRelay()
    let (a, _, ledgerId, _) = try await sharedPair(relay)
    relay.revokeAllTokens()
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<5 { group.addTask { _ = try await a.client.pull(ledgerId: ledgerId, after: 0, limit: 10) } }
        try await group.waitForAll()
    }
    #expect(a.client.hasToken)
}

@Test func offlineRetriesDoNotPileUp() async throws {
    let relay = FakeRelay()
    let (a, _, ledgerId, _) = try await sharedPair(relay)
    relay.withState { $0.offline = true; $0.requests.removeAll() }
    for _ in 0..<6 {
        await a.engine.schedule(ledgerId)
        try await Task.sleep(for: .milliseconds(60))
    }
    #expect(relay.withState { $0.requests.count } <= 2)
}

@Test func leavingPushesPendingEditsFirst() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    try b.store.createExpense(draft(ledgerId, payer: me.id, merchant: "最后一笔"))
    try await b.engine.leave(ledgerId: ledgerId)
    #expect(try b.store.syncLedgers().first?.state == .removed)
    try await a.engine.sync(ledgerId: ledgerId)
    #expect(try merchants(a.store).contains("最后一笔"))
}
