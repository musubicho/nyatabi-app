import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

private func draft(_ ledgerId: EntityID, payer: EntityID, merchant: String) -> ExpenseDraft {
    ExpenseDraft(ledgerId: ledgerId, merchant: merchant, occurredAt: Date(), currency: "JPY",
                 lines: [LineDraft(name: "x", amountMinor: 1200, consumers: [ConsumerDraft(payer)])],
                 payments: [PaymentDraft(payer, amountMinor: 1200)])
}

private func merchants(_ store: LedgerStore) throws -> [String] {
    try store.writer.read { try String.fetchAll($0, sql: "SELECT merchant FROM expense WHERE deletedAt IS NULL ORDER BY merchant") }
}

private func sharedPair(_ relay: FakeRelay) async throws -> (SyncDevice, SyncDevice, EntityID, Participant) {
    let a = try await SyncDevice(relay)
    let b = try await SyncDevice(relay)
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
    relay.dropSockets()
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    await #expect(throws: RelayError.offline) { try await a.engine.sync(ledgerId: ledgerId) }
    relay.withState { $0.offline = false }
    try await a.engine.sync(ledgerId: ledgerId)
    #expect(await b.reconnect())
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

@Test func aFailedPushKeepsTheActionsPendingAndTheLedgerWritable() async throws {
    let relay = FakeRelay()
    let (a, _, ledgerId, me) = try await sharedPair(relay)
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "Pending"))
    relay.withState { $0.failPushes = true }
    await #expect(throws: RelayError.server(500)) { try await a.engine.sync(ledgerId: ledgerId) }
    #expect(try a.store.rejectedActionCount() == 0)
    #expect(try a.store.pendingActions(ledgerId: ledgerId, limit: 500).count == 1)
    #expect(try a.store.syncLedgers().first?.state == .active)
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "Still editable"))
    relay.withState { $0.failPushes = false }
    try await a.engine.sync(ledgerId: ledgerId)
    #expect(try a.store.pendingActions(ledgerId: ledgerId, limit: 500).isEmpty)
}

@Test func deferredActionDoesNotHideLaterPages() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    let before = try #require(try b.store.syncLedgers().first?.cursor)
    relay.withState { relay in
        relay.socketPageSize = 2
        relay.sockets.forEach { $0.subscribed = false }
    }
    let payload = try #require(try await a.store.writer.read { try SyncAction.filter(Column("entity") == "ledger").fetchOne($0)?.payload })
    _ = try await a.client.push(ledgerId: ledgerId, actions: [SyncAction(id: HLC(physicalMs: 9_999_999_999_999, counter: 0, deviceId: a.store.actorId).id,
                                                                         ledgerId: ledgerId, entity: .ledger, entityId: ledgerId, payload: payload,
                                                                         actorId: a.store.actorId, serverSeq: nil)])
    for name in ["一", "二", "三", "四", "五"] { try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: name)) }
    try await a.engine.sync(ledgerId: ledgerId)
    #expect(try merchants(b.store).count == 1)
    await b.engine.refresh()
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
    let b = try await SyncDevice(relay)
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
        let device = try await SyncDevice(relay, store: a, client: client)
        let engine = device.engine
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
        relay.dropSockets()
        try a.updateExpense(id: expenseId, split(2000), expectedVersion: a.editableExpense(id: expenseId).version)
        try await Task.sleep(for: .milliseconds(2)) // B edits later than A even when the test runs within one clock tick.
        try b.store.updateExpense(id: expenseId, split(3000), expectedVersion: b.store.editableExpense(id: expenseId).version)
        await #expect(throws: RelayError.offline) { try await engine.sync(ledgerId: ledgerId) }
        #expect(try a.pendingActions(ledgerId: ledgerId, limit: 500).count == 1)
        await device.stop()
    }
    let reopened = try LedgerStore.onDisk(at: file, actorId: actor)
    #expect(try reopened.pendingActions(ledgerId: ledgerId, limit: 500).count == 1)
    #expect(try reopened.editableExpense(id: expenseId).draft.lines.first?.amountMinor == 2000)
    relay.withState { $0.offline = false }
    let device = try await SyncDevice(relay, store: reopened, client: RelayClient(baseURL: relay.baseURL, actorId: actor, defaults: preferences, session: relay.session))
    let engine = device.engine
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
    let (a, b, ledgerId, _) = try await sharedPair(relay)
    relay.withState { $0.socketPageSize = 2 }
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

    let fresh = try await SyncDevice(relay)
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

private func messages(_ relay: FakeRelay) -> [String: Int] { relay.withState { $0.clientMessages } }

private func settled(_ device: SyncDevice) async throws {
    device.time.advance(SyncEngine.outboxWindow)
    #expect(try await eventually { try device.store.pendingUploads(limit: 1).isEmpty })
    try await Task.sleep(for: .milliseconds(50))
}

private func windowOpens(_ device: SyncDevice, after naps: Int) async -> Bool {
    await eventually { device.time.naps.count > naps }
}

@Test func oneLocalWriteSendsExactlyOnePushAndTouchesNoOtherLedger() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    let (other, _) = try a.store.createLedger(name: "Other", currency: "JPY", myName: "innei")
    try await a.engine.share(ledgerId: other.id)
    try await settled(a)
    let before = messages(relay)
    let naps = a.time.naps.count
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    #expect(await windowOpens(a, after: naps))
    #expect(await a.engine.status == .syncing)
    a.time.advance(SyncEngine.outboxWindow)
    #expect(try await eventually { try merchants(b.store).contains("便利店") })
    #expect(await eventually { await a.engine.status == .idle })
    try await Task.sleep(for: .milliseconds(50))
    #expect(messages(relay).filter { $0.value != before[$0.key] } == ["push": before["push", default: 0] + 1])
    #expect(try a.store.pendingUploads(limit: 10).isEmpty)
}

@Test func twoWritesInsideTheWindowShareOnePush() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    try await settled(a)
    let pushes = messages(relay)["push", default: 0]
    let naps = a.time.naps.count
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "一"))
    #expect(await windowOpens(a, after: naps))
    a.time.advance(.milliseconds(100))
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "二"))
    try await Task.sleep(for: .milliseconds(50))
    #expect(messages(relay)["push", default: 0] == pushes)
    a.time.advance(.milliseconds(100))
    #expect(try await eventually { try merchants(b.store) == ["一", "二", "晚饭"] })
    try await Task.sleep(for: .milliseconds(50))
    #expect(messages(relay)["push"] == pushes + 1)
}

@Test func aPushDroppedBeforeItsAckIsResentAfterReconnectingWithoutADuplicateRow() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    try await settled(a)
    relay.withState { $0.dropBeforeAck = true }
    let naps = a.time.naps.count
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    let id = try #require(try a.store.pendingActions(ledgerId: ledgerId, limit: 500).first?.id)
    #expect(await windowOpens(a, after: naps))
    a.time.advance(SyncEngine.outboxWindow)
    #expect(await eventually { await a.engine.connection != .online })
    #expect(try a.store.pendingActions(ledgerId: ledgerId, limit: 500).count == 1)
    #expect(await a.reconnect())
    #expect(try await eventually { try a.store.pendingActions(ledgerId: ledgerId, limit: 500).isEmpty })
    let stored = relay.withState { $0.log[ledgerId.description.lowercased()]?.filter { $0.id == id } ?? [] }
    #expect(stored.count == 1)
    let seq = try await a.store.writer.read { try SyncAction.fetchOne($0, key: id)?.serverSeq }
    #expect(seq == stored.first?.seq)
    #expect(try merchants(b.store) == ["便利店", "晚饭"])
}

@Test func aPushTheRateLimitDroppedIsResentAfterTheHandshakeIsRedone() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    try await settled(a)
    relay.withState { relay in
        relay.rateLimitedMessages = 1
        relay.anonymousRateLimits = true
    }
    let hellos = messages(relay)["hello", default: 0]
    let naps = a.time.naps.count
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "便利店"))
    #expect(await windowOpens(a, after: naps))
    a.time.advance(SyncEngine.outboxWindow)
    #expect(await eventually { a.time.naps.contains(.seconds(1)) })
    #expect(try merchants(b.store) == ["晚饭"])
    a.time.advance(.seconds(1))
    #expect(try await eventually { try merchants(b.store) == ["便利店", "晚饭"] })
    #expect(try await eventually { try a.store.pendingActions(ledgerId: ledgerId, limit: 500).isEmpty })
    #expect(messages(relay)["hello"] == hellos + 1)
}

@Test func joinAndRestoreReturnOnlyAfterTheWholeCatchUp() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let (ledger, me) = try phone.store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    for name in ["一", "二", "三", "四", "五"] { try phone.store.createExpense(draft(ledger.id, payer: me.id, merchant: name)) }
    _ = try await phone.signIn("alice")
    try await phone.engine.setCloudSync(true)
    relay.withState { $0.socketPageSize = 1 }

    let friend = try await SyncDevice(relay)
    try await friend.engine.join(token: phone.client.createInvite(ledgerId: ledger.id, kind: .link).token)
    #expect(try merchants(friend.store).count == 5)

    let tablet = try await SyncDevice(relay)
    let (_, account) = try await tablet.signIn("alice")
    try await tablet.engine.restore(ledgerIds: account.ledgerIds, claimingFrom: account.deviceIds)
    #expect(try merchants(tablet.store).count == 5)
}

@Test func ownWritesDoNotCostAGapFetchWhenAPeerWritesNext() async throws {
    let relay = FakeRelay()
    let (a, b, ledgerId, me) = try await sharedPair(relay)
    let neko = try b.store.claimAsNew(ledgerId: ledgerId, name: "neko")
    try await b.engine.sync(ledgerId: ledgerId)
    try await a.engine.sync(ledgerId: ledgerId)
    let fetches = messages(relay)["fetch", default: 0]
    try a.store.createExpense(draft(ledgerId, payer: me.id, merchant: "mine"))
    try await a.engine.sync(ledgerId: ledgerId)
    try b.store.createExpense(draft(ledgerId, payer: neko.id, merchant: "theirs"))
    try await b.engine.sync(ledgerId: ledgerId)
    try await a.engine.sync(ledgerId: ledgerId)
    #expect(try merchants(a.store) == ["mine", "theirs", "晚饭"])
    try await Task.sleep(for: .milliseconds(50))
    #expect(messages(relay)["fetch", default: 0] == fetches)
}
