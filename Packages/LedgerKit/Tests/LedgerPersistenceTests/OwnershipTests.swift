import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private func dinner(_ ledgerId: EntityID, payer: EntityID, merchant: String = "Dinner", amount: Int64 = 3000) -> ExpenseDraft {
    ExpenseDraft(ledgerId: ledgerId, merchant: merchant, occurredAt: Date(), currency: "JPY",
                 lines: [LineDraft(name: "x", amountMinor: amount, consumers: [ConsumerDraft(payer)])],
                 payments: [PaymentDraft(payer, amountMinor: amount)])
}

private func uploadAll(_ store: LedgerStore, _ ledgerId: EntityID) throws {
    let pending = try store.pendingActions(ledgerId: ledgerId, limit: 500)
    try store.markUploaded(pending.enumerated().map { ($1.id, Int64($0 + 1)) })
}

@Test func aLedgerWithoutSyncStateOrSharedByMeIsMine() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "innei")
    #expect(try store.isOwner(ledgerId: ledger.id))
    try store.markShared(ledgerId: ledger.id)
    #expect(try store.isOwner(ledgerId: ledger.id))
    try store.setRole(ledgerId: ledger.id, .member)
    #expect(try !store.isOwner(ledgerId: ledger.id))
    #expect(try store.syncLedgers().first?.role == .member)
}

@Test func aMemberCannotChangeTheLedgerButCanRecordAndSetRates() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "innei")
    try store.markShared(ledgerId: ledger.id)
    try store.setRole(ledgerId: ledger.id, .member)

    #expect(throws: SyncWriteError.notOwner) { try store.setLedgerTimeZone(id: ledger.id, timeZone: "Asia/Tokyo") }
    #expect(throws: SyncWriteError.notOwner) { try store.archiveLedger(id: ledger.id) }
    #expect(throws: SyncWriteError.notOwner) { try store.setSettlementCurrency(ledgerId: ledger.id, currency: "CNY") }
    _ = try store.createExpense(dinner(ledger.id, payer: me.id))
    try store.setRates(ledgerId: ledger.id, ["CNY": Decimal(string: "0.05")!], source: .manual)
    #expect(try store.writer.read { try Ledger.fetchOne($0, key: ledger.id.description)?.archivedAt } == nil)
}

@Test func aRefusedEditRollsBackToTheNewestVersionTheServerKept() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "innei")
    try store.markShared(ledgerId: ledger.id)
    let expense = try store.createExpense(dinner(ledger.id, payer: me.id, merchant: "Ramen"))
    try uploadAll(store, ledger.id)
    _ = try store.updateExpense(id: expense.id, dinner(ledger.id, payer: me.id, merchant: "Sushi"), expectedVersion: expense.version)
    let refused = try #require(try store.pendingActions(ledgerId: ledger.id, limit: 10).first)

    let count = try store.rollBackRefused([refused.id])

    #expect(count == 1)
    #expect(try store.writer.read { try Expense.fetchOne($0, key: expense.id.description)?.merchant } == "Ramen")
    #expect(try store.rejectedActionCount() == 1)
    #expect(try store.pendingActions(ledgerId: ledger.id, limit: 10).isEmpty)
}

@Test func aRefusedRecordTheServerNeverAcceptedDisappearsLocally() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "innei")
    try store.markShared(ledgerId: ledger.id)
    try uploadAll(store, ledger.id)
    let expense = try store.createExpense(dinner(ledger.id, payer: me.id))
    let refused = try #require(try store.pendingActions(ledgerId: ledger.id, limit: 10).first)

    _ = try store.rollBackRefused([refused.id])

    #expect(try store.writer.read { try Expense.fetchOne($0, key: expense.id.description)?.deletedAt } != nil)
    #expect(try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM journalTx WHERE sourceId = ?", arguments: [expense.id.description]) } == 0)
}

@Test func aRefusedVersionNoLongerHidesAnOlderVersionAPeerGotAccepted() throws {
    let owner = try LedgerStore.inMemory()
    let (ledger, me) = try owner.createLedger(name: "Kyoto", currency: "JPY", myName: "innei")
    let expense = try owner.createExpense(dinner(ledger.id, payer: me.id, merchant: "Ramen"))
    let member = try LedgerStore.inMemory()
    _ = try member.applyRemote(try owner.writer.read { try SyncAction.order(Column("id")).fetchAll($0) })
    try member.markShared(ledgerId: ledger.id)
    try uploadAll(member, ledger.id)
    _ = try owner.updateExpense(id: expense.id, dinner(ledger.id, payer: me.id, merchant: "Peer edit"), expectedVersion: expense.version)
    let peerEdit = try #require(try owner.writer.read { try SyncAction.order(Column("id").desc).fetchOne($0) })
    let current = try #require(try member.writer.read { try Expense.fetchOne($0, key: expense.id.description) })
    Thread.sleep(forTimeInterval: 0.01)
    _ = try member.updateExpense(id: expense.id, dinner(ledger.id, payer: me.id, merchant: "Refused"), expectedVersion: current.version)
    let refused = try #require(try member.pendingActions(ledgerId: ledger.id, limit: 10).first)
    try member.rollBackRefused([refused.id])

    _ = try member.applyRemote([SyncAction(id: peerEdit.id, ledgerId: peerEdit.ledgerId, entity: peerEdit.entity, entityId: peerEdit.entityId,
                                           payload: peerEdit.payload, actorId: peerEdit.actorId, serverSeq: 9)])

    #expect(try member.writer.read { try Expense.fetchOne($0, key: expense.id.description)?.merchant } == "Peer edit")
}
