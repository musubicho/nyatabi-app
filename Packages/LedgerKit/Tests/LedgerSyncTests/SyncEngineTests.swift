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
        let actor = EntityID()
        store = try LedgerStore.inMemory(actorId: actor)
        client = makeClient(relay, actorId: actor)
        engine = SyncEngine(store: store, client: client, pageSize: pageSize)
    }
}

private func draft(_ ledgerId: EntityID, payer: EntityID, merchant: String) -> ExpenseDraft {
    ExpenseDraft(ledgerId: ledgerId, merchant: merchant, occurredAt: Date(), currency: "JPY",
                 lines: [LineDraft(name: "x", amountMinor: 1200, consumers: [ConsumerDraft(payer)])],
                 payments: [PaymentDraft(payer, amountMinor: 1200)])
}

private func merchants(_ store: LedgerStore) throws -> [String] {
    try store.writer.read { try String.fetchAll($0, sql: "SELECT merchant FROM expense WHERE deletedAt IS NULL ORDER BY merchant") }
}

private func sharedPair(_ relay: FakeRelay, pageSize: Int = 500) async throws -> (Device, Device, EntityID, Participant) {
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

@Test func cloudSynchronizationDoesNotTreatRevokedAccessAsUploadedData() async throws {
    let relay = FakeRelay()
    let (_, device, ledgerId, _) = try await sharedPair(relay)
    let requirements = try device.store.cloudLedgerRead(method: "ledger", arguments: JSONEncoder().encode([ledgerId.description])).requirements
    #expect(try device.store.checkUploaded(requirements))
    relay.remove(device: device.store.actorId, from: ledgerId)
    await #expect(throws: RelayError.forbidden) { try await device.engine.synchronize(requirements) }
    #expect(try device.store.syncLedgers().first?.state == .removed)
    await #expect(throws: RelayError.forbidden) { try await device.engine.synchronize(requirements) }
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
    let lines = ["event: seq", #"data: {"ledgerId":"123456789","seq":7}"#, "", "event: ping", "data: {}", "",
                 "event: removed", #"data: {"ledgerId":"123456789"}"#]
    let events = lines.compactMap { parser.feed($0) }
    let id = EntityID("123456789")!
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
    #expect(try await b.store.writer.read { try Ledger.fetchOne($0, key: ledgerId.description)?.deletedAt } == nil)
    try b.store.setRates(ledgerId: ledgerId, ["USD": 150], source: .manual)
    try await b.engine.sync(ledgerId: ledgerId)
    try await a.engine.sync(ledgerId: ledgerId)
    #expect(try await a.store.writer.read { try Ledger.fetchOne($0, key: ledgerId.description)?.deletedAt } == nil)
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

@Test func offlineConflictSurvivesReopenAndRestoringRebuildsBothBalances() async throws {
    let relay = FakeRelay()
    let folder = FileManager.default.temporaryDirectory.appending(path: EntityID().description)
    defer { try? FileManager.default.removeItem(at: folder) }
    let actor = EntityID()
    let file = folder.appending(path: "ledger.sqlite")
    let b = try Device(relay)
    let preferences = UserDefaults(suiteName: EntityID().description)!
    let ledgerId: EntityID
    let expenseId: EntityID
    let payerId: EntityID
    let friendId: EntityID
    func split(_ amount: Int64) -> ExpenseDraft {
        ExpenseDraft(ledgerId: ledgerId, merchant: "QA dinner", occurredAt: Date(), currency: "JPY",
                     lines: [LineDraft(name: "dinner", amountMinor: amount, consumers: [ConsumerDraft(payerId), ConsumerDraft(friendId)])],
                     payments: [PaymentDraft(payerId, amountMinor: amount)])
    }
    do {
        let a = try LedgerStore.onDisk(at: file, actorId: actor)
        let client = RelayClient(baseURL: relay.baseURL, actorId: actor, defaults: preferences, session: relay.session)
        let engine = SyncEngine(store: a, client: client)
        let (ledger, me) = try a.createLedger(name: "Sync QA", currency: "JPY", members: ["B"], myName: "A")
        ledgerId = ledger.id
        payerId = me.id
        friendId = try #require(try a.unclaimedParticipants(ledgerId: ledgerId).first?.id)
        expenseId = try a.createExpense(split(1000)).id
        try await engine.share(ledgerId: ledgerId)
        let invite = try await client.createInvite(ledgerId: ledgerId, kind: .link)
        try await b.engine.join(token: invite.token)
        try b.store.claim(ledgerId: ledgerId, participantId: friendId)
        try await b.engine.sync(ledgerId: ledgerId)
        try await engine.sync(ledgerId: ledgerId)
        relay.withState { $0.offline = true }
        try a.updateExpense(id: expenseId, split(2000), expectedVersion: a.editableExpense(id: expenseId).version)
        try await Task.sleep(for: .milliseconds(2)) // B edits later than A even when the test runs within one clock tick.
        try b.store.updateExpense(id: expenseId, split(3000), expectedVersion: b.store.editableExpense(id: expenseId).version)
        await #expect(throws: RelayError.offline) { try await engine.sync(ledgerId: ledgerId) }
        #expect(try a.pendingActions(ledgerId: ledgerId, limit: 500).count == 1)
    }
    let reopened = try LedgerStore.onDisk(at: file, actorId: actor)
    #expect(try reopened.pendingActions(ledgerId: ledgerId, limit: 500).count == 1)
    #expect(try reopened.editableExpense(id: expenseId).draft.lines.first?.amountMinor == 2000)
    let engine = SyncEngine(store: reopened, client: RelayClient(baseURL: relay.baseURL, actorId: actor, defaults: preferences, session: relay.session))
    relay.withState { $0.offline = false }
    try await b.engine.sync(ledgerId: ledgerId)
    try await engine.sync(ledgerId: ledgerId)
    try await b.engine.sync(ledgerId: ledgerId)
    for store in [reopened, b.store] {
        #expect(try store.editableExpense(id: expenseId).draft.lines.first?.amountMinor == 3000)
        let balances = try await store.writer.read { try LedgerStore.fetchBalances($0, ledgerId: ledgerId) }
        #expect(balances.first { $0.participantId == payerId }?.netMinor == 1500)
        #expect(balances.first { $0.participantId == friendId }?.netMinor == -1500)
    }
    try reopened.restoreMyVersion(expenseId: expenseId)
    try await engine.sync(ledgerId: ledgerId)
    try await b.engine.sync(ledgerId: ledgerId)
    for store in [reopened, b.store] {
        #expect(try store.editableExpense(id: expenseId).draft.lines.first?.amountMinor == 2000)
        let balances = try await store.writer.read { try LedgerStore.fetchBalances($0, ledgerId: ledgerId) }
        #expect(balances.first { $0.participantId == payerId }?.netMinor == 1000)
        #expect(balances.first { $0.participantId == friendId }?.netMinor == -1000)
        #expect(try store.pendingActions(ledgerId: ledgerId, limit: 500).isEmpty)
    }
}

@Test func erasedServerRebuildsFromLocalHistoryIncludingOtherAuthors() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, _) = try await sharedPair(relay, pageSize: 2)
    let guest = try b.store.claimAsNew(ledgerId: ledgerId, name: "Guest")
    try b.store.createExpense(draft(ledgerId, payer: guest.id, merchant: "Remote meal"))
    try await b.engine.sync(ledgerId: ledgerId)
    try await a.engine.sync(ledgerId: ledgerId)
    let original = try await a.store.writer.read { try SyncAction.fetchAll($0).map { ($0.id, $0.actorId) } }
    let generation = try #require(a.store.syncLedgers().first?.generation)

    relay.eraseServer()
    try a.store.createExpense(draft(ledgerId, payer: guest.id, merchant: "After reset"))
    try await a.engine.sync(ledgerId: ledgerId)
    #expect(try a.store.syncLedgers().first?.state == .active)
    #expect(try a.store.syncLedgers().first?.generation != generation)
    #expect(try a.store.pendingActions(ledgerId: ledgerId, limit: 500).isEmpty)
    #expect(try a.store.rejectedActionCount() == 0)
    let requirements = try a.store.cloudLedgerRead(method: "ledger", arguments: JSONEncoder().encode([ledgerId.description])).requirements
    #expect(try a.store.checkUploaded(requirements))

    let fresh = try Device(relay, pageSize: 2)
    try await fresh.engine.join(token: a.client.createInvite(ledgerId: ledgerId, kind: .link).token)
    #expect(try merchants(fresh.store) == ["After reset", "Remote meal", "晚饭"])
    let restored = try await fresh.store.writer.read { try SyncAction.fetchAll($0) }
    for (id, author) in original { #expect(restored.contains { $0.id == id && $0.actorId == author }) }
    let count = restored.count
    try await a.engine.sync(ledgerId: ledgerId)
    try await fresh.engine.sync(ledgerId: ledgerId)
    #expect(try await fresh.store.writer.read { try SyncAction.fetchCount($0) } == count)
}

@Test func anOlderReplicaCannotOverwriteNewerChangesWhenAnotherDeviceRebuiltTheServer() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    for device in [a, b] {
        let session = try await device.client.signIn(appleIdToken: "same-user", nonce: "n")
        _ = try await device.client.bindDevice(sessionToken: session)
    }
    let id = try #require(try await a.store.writer.read { try Expense.fetchOne($0)?.id })
    try b.store.updateExpense(id: id, draft(ledgerId, payer: me.id, merchant: "Older offline edit"), expectedVersion: b.store.editableExpense(id: id).version)
    try await Task.sleep(for: .milliseconds(2))
    try a.store.updateExpense(id: id, draft(ledgerId, payer: me.id, merchant: "Newer edit"), expectedVersion: a.store.editableExpense(id: id).version)
    let previousGeneration = try #require(b.store.syncLedgers().first?.generation)
    relay.eraseReplica(ledgerId)
    try await a.engine.sync(ledgerId: ledgerId)
    // B did not create the replacement ledger. Its own old cursor/receipts still need resetting.
    try await b.engine.sync(ledgerId: ledgerId)
    try await a.engine.sync(ledgerId: ledgerId)
    for store in [a.store, b.store] {
        #expect(try merchants(store) == ["Newer edit"])
        #expect(try store.syncLedgers().first?.generation != previousGeneration)
        #expect(try store.pendingActions(ledgerId: ledgerId, limit: 500).isEmpty)
        #expect(try store.rejectedActionCount() == 0)
    }
}

@Test func aGenericForbiddenResponseDoesNotRevokeLocalWriteAccess() async throws {
    let relay = FakeRelay()
    let (a, _, ledgerId, me) = try await sharedPair(relay)
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "Pending"))
    relay.withState { $0.forcedPushStatus = 403 }
    await #expect(throws: RelayError.forbidden) { try await a.engine.sync(ledgerId: ledgerId) }
    #expect(try a.store.syncLedgers().first?.state == .active)
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "Still editable"))
    relay.withState { $0.forcedPushStatus = nil }
    try await a.engine.sync(ledgerId: ledgerId)
    #expect(try a.store.pendingActions(ledgerId: ledgerId, limit: 500).isEmpty)
}
