import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Synchronization
import Testing

private func dinner(_ ledgerId: EntityID, payer: EntityID, merchant: String = "晚饭", amount: Int64 = 3000) -> ExpenseDraft {
    ExpenseDraft(ledgerId: ledgerId, merchant: merchant, occurredAt: Date(), currency: "JPY",
                 lines: [LineDraft(name: "x", amountMinor: amount, consumers: [ConsumerDraft(payer)])],
                 payments: [PaymentDraft(payer, amountMinor: amount)])
}

@Test func sharingTracksCursorAndPendingUploads() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    #expect(try store.syncLedgers().isEmpty)

    try store.markShared(ledgerId: ledger.id)
    #expect(try store.syncLedgers().map(\.ledgerId) == [ledger.id])
    let pending = try store.pendingActions(ledgerId: ledger.id, limit: 500)
    #expect(pending.count == 3)
    #expect(pending.map(\.id) == pending.map(\.id).sorted())

    try store.markUploaded([(pending[0].id, 1), (pending[1].id, 2)])
    try store.markRejected(pending[2].id)
    #expect(try store.pendingActions(ledgerId: ledger.id, limit: 500).isEmpty)
    #expect(try store.rejectedActionCount() == 1)

    try store.advanceCursor(ledgerId: ledger.id, to: 7)
    #expect(try store.syncLedgers().first?.cursor == 7)
}

@Test func removedLedgerRejectsEveryWriteAtomically() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    let (other, _) = try store.createLedger(name: "聚餐", currency: "CNY", myName: "innei")
    try store.markShared(ledgerId: ledger.id)
    try store.setSyncState(ledgerId: ledger.id, .removed)

    #expect(throws: SyncWriteError.ledgerReadOnly) { try store.createExpense(dinner(ledger.id, payer: me.id)) }
    #expect(throws: SyncWriteError.ledgerReadOnly) { try store.addParticipant(ledgerId: ledger.id, name: "neko") }
    #expect(throws: SyncWriteError.ledgerReadOnly) {
        _ = try store.syncWrite { db in
            try db.execute(sql: "UPDATE ledger SET name = 'x' WHERE id IN (?, ?)", arguments: [ledger.id.description, other.id.description])
            try SyncLog.touch(db, .ledger, other.id)
            try SyncLog.touch(db, .ledger, ledger.id)
        }
    }
    #expect(try store.writer.read { try Ledger.fetchOne($0, key: other.id.description)?.name } == "聚餐")
    #expect(try store.writer.read { try Expense.fetchCount($0) } == 0)

    try store.discardLocalCopy(ledgerId: ledger.id)
    #expect(try store.writer.read { try Ledger.fetchOne($0, key: ledger.id.description)?.deletedAt } != nil)
}

@Test func joinerClaimsAnUnclaimedParticipantOrANewOne() throws {
    let owner = try LedgerStore.inMemory()
    let (ledger, _) = try owner.createLedger(name: "冲绳", currency: "JPY", members: ["neko", "momo"], myName: "innei")
    let joiner = try replica(of: owner)
    let joinerStore = joiner
    #expect(try joinerStore.hasClaimed(ledgerId: ledger.id) == false)
    #expect(try joinerStore.unclaimedParticipants(ledgerId: ledger.id).map(\.name).sorted() == ["momo", "neko"])

    let neko = try #require(try joinerStore.unclaimedParticipants(ledgerId: ledger.id).first { $0.name == "neko" })
    try joinerStore.claim(ledgerId: ledger.id, participantId: neko.id)
    #expect(try joinerStore.hasClaimed(ledgerId: ledger.id))
    #expect(try joinerStore.unclaimedParticipants(ledgerId: ledger.id).map(\.name) == ["momo"])

    let late = try LedgerStore.inMemory()
    #expect(try late.applyRemote(delivered(try actions(owner))).isEmpty)
    let created = try late.claimAsNew(ledgerId: ledger.id, name: "百合")
    #expect(created.name == "百合")
    #expect(try late.hasClaimed(ledgerId: ledger.id))
    #expect(try late.writer.read { try Member.filter(Column("actorId") == late.actorId.description).fetchOne($0)?.participantId } == created.id)
}

@Test func restoreMyVersionBringsBackMyLastEditAsANewAction() throws {
    let a = try LedgerStore.inMemory(actorId: EntityID())
    let (ledger, me) = try a.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    let expense = try a.createExpense(dinner(ledger.id, payer: me.id))
    let b = try replica(of: a)
    let neko = try b.claimAsNew(ledgerId: ledger.id, name: "neko")

    let mine = try a.editableExpense(id: expense.id)
    var myDraft = mine.draft
    myDraft.merchant = "A 的版本"
    try a.updateExpense(id: expense.id, myDraft, expectedVersion: mine.version)
    #expect(try a.overwrittenExpense(id: expense.id) == nil)

    let theirs = try b.editableExpense(id: expense.id)
    var theirDraft = theirs.draft
    theirDraft.merchant = "B 的版本"
    try b.updateExpense(id: expense.id, theirDraft, expectedVersion: theirs.version)
    let known = Set(try actions(a).map(\.id))
    #expect(try a.applyRemote(delivered(try actions(b).filter { !known.contains($0.id) })).isEmpty)
    #expect(try a.writer.read { try Expense.fetchOne($0, key: expense.id.description)?.merchant } == "B 的版本")

    let overwritten = try #require(try a.overwrittenExpense(id: expense.id))
    #expect(overwritten.editorName == neko.name)
    try a.restoreMyVersion(expenseId: expense.id)
    let restored = try a.editableExpense(id: expense.id)
    #expect(restored.draft.merchant == "A 的版本")
    #expect(restored.version > theirs.version + 1)
    #expect(try a.overwrittenExpense(id: expense.id) == nil)
    #expect(try a.pendingActions(ledgerId: ledger.id, limit: 500).last?.entityId == expense.id)
}


@Test func launchBackfillDoesNotTripOnReadOnlyLedgers() throws {
    let queue = try DatabaseQueue()
    let actor = EntityID()
    let store = try LedgerStore(writer: queue, actorId: actor)
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try store.markShared(ledgerId: ledger.id)
    try store.setSyncState(ledgerId: ledger.id, .removed)
    try queue.write { db in
        try db.execute(sql: "INSERT INTO participant (id, ledgerId, name, createdAt, updatedAt, version, createdBy, updatedBy) VALUES (?, ?, 'raw', ?, ?, 1, ?, ?)",
                       arguments: [EntityID().description, ledger.id.description, Date(), Date(), actor.description, actor.description])
    }
    #expect(throws: Never.self) { _ = try LedgerStore(writer: queue, actorId: actor) }
}

@Test func autoClaimFollowsASiblingDeviceOnceAndOnlyOnce() throws {
    let owner = try LedgerStore.inMemory()
    let (ledger, me) = try owner.createLedger(name: "冲绳", currency: "JPY", members: ["neko"], myName: "innei")
    let sibling = try replica(of: owner)
    try sibling.markShared(ledgerId: ledger.id)
    let members = { try sibling.writer.read { try Member.filter(Column("actorId") == sibling.actorId.description).fetchAll($0) } }

    try sibling.autoClaim(ledgerId: ledger.id, deviceIds: [EntityID()])
    #expect(try members().isEmpty)

    try sibling.autoClaim(ledgerId: ledger.id, deviceIds: [owner.actorId, sibling.actorId])
    #expect(try members().map(\.participantId) == [me.id])
    #expect(try sibling.pendingActions(ledgerId: ledger.id, limit: 500).map(\.entity) == [.member])

    try sibling.autoClaim(ledgerId: ledger.id, deviceIds: [owner.actorId, sibling.actorId])
    #expect(try members().count == 1)
    #expect(try sibling.pendingActions(ledgerId: ledger.id, limit: 500).count == 1)
    #expect(try sibling.unclaimedParticipants(ledgerId: ledger.id).map(\.name) == ["neko"])
}

@Test func deletingTheAccountFreesSoloLedgersAndLeavesTheRestToSync() throws {
    let store = try LedgerStore.inMemory()
    try store.setBillingAccess(proExpiresAt: .distantFuture)
    let (solo, me) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    let (shared, _) = try store.createLedger(name: "聚餐", currency: "CNY", myName: "innei")
    let (local, _) = try store.createLedger(name: "日常", currency: "CNY", myName: "innei")
    for ledger in [solo, shared] {
        try store.markShared(ledgerId: ledger.id)
        let pending = try store.pendingActions(ledgerId: ledger.id, limit: 500)
        try store.markUploaded(pending.enumerated().map { ($1.id, Int64($0 + 1)) })
    }
    #expect(try store.unsharedLedgerIds() == [local.id])

    try store.detachAccount(soloLedgerIds: [solo.id])
    #expect(try store.syncLedgers().map(\.ledgerId) == [shared.id])
    #expect(try store.syncLedgers().first?.state == .active)
    #expect(try store.unsharedLedgerIds() == [solo.id, local.id])
    #expect(try store.pendingActions(ledgerId: solo.id, limit: 500).count == 3)
    try store.createExpense(dinner(solo.id, payer: me.id))
}

@Test func claimingNamesAFreshProfileButKeepsAnExistingName() throws {
    let owner = try LedgerStore.inMemory()
    let (ledger, _) = try owner.createLedger(name: "冲绳", currency: "JPY", members: ["小林", "momo"], myName: "innei")

    let fresh = try replica(of: owner)
    #expect(try fresh.profile() == nil)
    let kobayashi = try #require(try fresh.unclaimedParticipants(ledgerId: ledger.id).first { $0.name == "小林" })
    try fresh.claim(ledgerId: ledger.id, participantId: kobayashi.id)
    #expect(try fresh.profile()?.displayName == "小林")

    let named = try replica(of: owner)
    try named.setProfileName("阿林")
    let momo = try #require(try named.unclaimedParticipants(ledgerId: ledger.id).first { $0.name == "momo" })
    try named.claim(ledgerId: ledger.id, participantId: momo.id)
    #expect(try named.profile()?.displayName == "阿林")

    let late = try replica(of: owner)
    try late.claimAsNew(ledgerId: ledger.id, name: " 百合 ")
    #expect(try late.profile()?.displayName == "百合")

    let lateNamed = try replica(of: owner)
    try lateNamed.setProfileName("阿林")
    try lateNamed.claimAsNew(ledgerId: ledger.id, name: "百合")
    #expect(try lateNamed.profile()?.displayName == "阿林")
}

@Test(.timeLimit(.minutes(1))) func observingASyncLedgerSeesItsStateChange() async throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try store.markShared(ledgerId: ledger.id)
    var states = store.observeSyncLedger(ledgerId: ledger.id).values(in: store.writer).makeAsyncIterator()
    #expect(try await states.next()??.state == .active)
    try store.setSyncState(ledgerId: ledger.id, .removed)
    #expect(try await states.next()??.state == .removed)
}

@Test func autoClaimNamesAFreshProfileButKeepsAnExistingName() throws {
    let owner = try LedgerStore.inMemory()
    let (ledger, _) = try owner.createLedger(name: "702 合租", type: "notebook", currency: "CNY", myName: "小林")

    let reinstall = try replica(of: owner)
    #expect(try reinstall.profile() == nil)
    try reinstall.autoClaim(ledgerId: ledger.id, deviceIds: [owner.actorId])
    #expect(try reinstall.profile()?.displayName == "小林")

    let named = try replica(of: owner)
    try named.setProfileName("阿林")
    try named.autoClaim(ledgerId: ledger.id, deviceIds: [owner.actorId])
    #expect(try named.profile()?.displayName == "阿林")
}

@Test func receivingParksAnActionMissingItsDependencyAndStillMovesTheCursorToTheFrameEnd() throws {
    let source = try LedgerStore.inMemory()
    let (ledger, me) = try source.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try source.createExpense(dinner(ledger.id, payer: me.id, merchant: "一"))
    let log = delivered(try actions(source))
    let target = try LedgerStore.inMemory()
    try target.markShared(ledgerId: ledger.id)
    let expense = try #require(log.last { $0.entity == .expense })
    try target.receive(ledgerId: ledger.id, actions: [expense], through: 9)
    #expect(try target.syncLedgers().first?.cursor == 9)
    #expect(try target.parkedActions().map(\.reason) == [.dependency])

    try target.receive(ledgerId: ledger.id, actions: log.filter { $0.entity != .expense }, through: 9)
    #expect(try target.parkedActionCount() == 0)
    #expect(try target.writer.read { try String.fetchAll($0, sql: "SELECT merchant FROM expense") } == ["一"])
}

@Test func anActionFromTheFutureIsParkedUntilTheClockCatchesUp() throws {
    let source = try LedgerStore.inMemory()
    let (ledger, me) = try source.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try source.createExpense(dinner(ledger.id, payer: me.id, merchant: "未来"))
    var log = delivered(try actions(source))
    let index = try #require(log.lastIndex { $0.entity == .expense })
    let ahead = Date().addingTimeInterval(2 * 86_400)
    log[index].id = HLC(physicalMs: Int64(ahead.timeIntervalSince1970 * 1000), counter: 0, deviceId: source.actorId).id
    let now = Mutex(Date())
    let target = try LedgerStore.inMemory(clock: { now.withLock { $0 } })
    try target.markShared(ledgerId: ledger.id)
    try target.receive(ledgerId: ledger.id, actions: log, through: Int64(log.count))
    #expect(try target.syncLedgers().first?.cursor == Int64(log.count))
    #expect(try target.parkedActions().map(\.reason) == [.future])

    now.withLock { $0 = ahead.addingTimeInterval(60) }
    try target.retryParked()
    #expect(try target.parkedActionCount() == 0)
    #expect(try target.writer.read { try String.fetchAll($0, sql: "SELECT merchant FROM expense") } == ["未来"])
}

@Test func anActionThisBuildCannotStoreIsParkedInsteadOfDropped() throws {
    let source = try LedgerStore.inMemory()
    let (ledger, _) = try source.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    var log = delivered(try actions(source))
    let target = try LedgerStore.inMemory()
    try target.markShared(ledgerId: ledger.id)
    let participant = try #require(log.firstIndex { $0.entity == .participant })
    log[participant].payload = #"{"participantV2":[{"id":"\#(log[participant].entityId)","ledgerId":"\#(ledger.id)"}]}"#
    try target.receive(ledgerId: ledger.id, actions: log, through: Int64(log.count))
    #expect(try target.syncLedgers().first?.cursor == Int64(log.count))
    let parked = try target.parkedActions()
    #expect(parked.first { $0.reason == .unsupported }?.actionId == log[participant].id)
    #expect(parked.filter { $0.reason == .unsupported }.count == 1)
}

@Test func aFailedReceiveKeepsNeitherTheRowsNorTheCursor() throws {
    let source = try LedgerStore.inMemory()
    let (ledger, me) = try source.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try source.createExpense(dinner(ledger.id, payer: me.id))
    let target = try LedgerStore.inMemory()
    try target.markShared(ledgerId: ledger.id)
    try target.writer.write { try $0.execute(sql: "CREATE TEMP TRIGGER killed BEFORE UPDATE OF cursor ON syncLedger BEGIN SELECT RAISE(ABORT, 'killed'); END") }
    #expect(throws: (any Error).self) { try target.receive(ledgerId: ledger.id, actions: delivered(try actions(source)), through: 99) }
    #expect(try target.writer.read { try SyncAction.fetchCount($0) } == 0)
    #expect(try target.syncLedgers().first?.cursor == 0)
}

private func versions(_ store: LedgerStore, _ expenseId: EntityID) throws -> [SyncAction] {
    try store.writer.read { try SyncAction.filter(Column("entityId") == expenseId.description).order(Column("id")).fetchAll($0) }
}

private func editedTwice(_ store: LedgerStore) throws -> (EntityID, EntityID) {
    let (ledger, me) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "innei")
    try store.markShared(ledgerId: ledger.id)
    let expense = try store.createExpense(dinner(ledger.id, payer: me.id, merchant: "一"))
    var version = try store.updateExpense(id: expense.id, dinner(ledger.id, payer: me.id, merchant: "二"), expectedVersion: expense.version)
    version = try store.updateExpense(id: expense.id, dinner(ledger.id, payer: me.id, merchant: "三"), expectedVersion: version)
    return (ledger.id, expense.id)
}

@Test func pendingUploadsOfferOnlyTheNewestVersionOfEachEntity() throws {
    let store = try LedgerStore.inMemory()
    let (_, expenseId) = try editedTwice(store)
    let all = try versions(store, expenseId)
    #expect(all.count == 3)
    let pending = try store.pendingUploads(limit: 100).filter { $0.entityId == expenseId }
    #expect(pending.map(\.id) == [all[2].id])
}

@Test func acceptingTheNewestVersionCoversTheOlderOnes() throws {
    let store = try LedgerStore.inMemory()
    let (_, expenseId) = try editedTwice(store)
    let all = try versions(store, expenseId)
    try store.markUploaded([(all[2].id, 7)])
    #expect(try versions(store, expenseId).map(\.serverSeq) == [0, 0, 7])
    #expect(try store.pendingUploads(limit: 100).contains { $0.entityId == expenseId } == false)
}

@Test func rejectingTheNewestVersionOffersTheNextOlderOne() throws {
    let store = try LedgerStore.inMemory()
    let (_, expenseId) = try editedTwice(store)
    let all = try versions(store, expenseId)
    try store.markRejected(all[2].id)
    #expect(try store.pendingUploads(limit: 100).filter { $0.entityId == expenseId }.map(\.id) == [all[1].id])
}

@Test func aGenerationChangeRequeuesOnlyEachEntitysLatestVersion() throws {
    let store = try LedgerStore.inMemory()
    let (ledgerId, expenseId) = try editedTwice(store)
    try store.prepareSync(ledgerId: ledgerId, generation: "g1", shared: true)
    let all = try versions(store, expenseId)
    try store.markUploaded(all.enumerated().map { ($0.element.id, Int64($0.offset + 1)) })
    try store.prepareSync(ledgerId: ledgerId, generation: "g2", shared: true)
    #expect(try versions(store, expenseId).map(\.serverSeq) == [0, 0, nil])
}

@Test func turningCloudSyncOffRequeuesOnlyEachEntitysLatestVersion() throws {
    let store = try LedgerStore.inMemory()
    let (ledgerId, expenseId) = try editedTwice(store)
    let all = try versions(store, expenseId)
    try store.markUploaded(all.enumerated().map { ($0.element.id, Int64($0.offset + 1)) })
    try store.detachAccount(soloLedgerIds: [ledgerId])
    #expect(try versions(store, expenseId).map(\.serverSeq) == [0, 0, nil])
}
