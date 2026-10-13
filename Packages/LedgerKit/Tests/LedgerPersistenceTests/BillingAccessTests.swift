import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

@Test func ledgerSlotsExcludeInvitationsAndAreReleasedByCompletionAndDeletion() throws {
    let store = try LedgerStore.inMemory()
    let peer = try LedgerStore.inMemory()
    let first = try store.createLedger(name: "日常", currency: "CNY", myName: "我").ledger
    let second = try store.createLedger(name: "旅行", currency: "CNY").ledger
    _ = try peer.createLedger(name: "朋友的旅行", currency: "CNY", myName: "朋友")
    let remote = try peer.writer.read { try SyncAction.fetchAll($0) }
    #expect(try store.applyRemote(remote).isEmpty)
    #expect(try store.ownedActiveLedgers().count == 2)
    #expect(throws: BillingAccessError.ledgerLimit) { try store.createLedger(name: "第三本", currency: "CNY") }
    try store.archiveLedger(id: first.id)
    _ = try store.createLedger(name: "新旅行", currency: "CNY")
    #expect(throws: BillingAccessError.ledgerLimit) { try store.unarchiveLedger(id: first.id) }
    #expect(try store.writer.read { try Ledger.fetchOne($0, key: first.id)?.archivedAt } != nil)
    try store.deleteLedger(id: second.id)
    try store.unarchiveLedger(id: first.id)
    #expect(throws: BillingAccessError.ledgerLimit) { try store.restoreLedger(id: second.id) }
}

@Test func proExpiryPreservesWritesAndLinkedDeviceLedgersShareTheLimit() throws {
    let store = try LedgerStore.inMemory()
    let peer = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "日常", currency: "CNY", myName: "我")
    _ = try peer.createLedger(name: "另一台设备", currency: "CNY", myName: "我")
    _ = try store.applyRemote(peer.writer.read { try SyncAction.fetchAll($0) })
    try store.setBillingActors([peer.actorId])
    #expect(throws: BillingAccessError.ledgerLimit) { try store.createLedger(name: "第三本", currency: "CNY") }
    try store.setBillingAccess(proExpiresAt: Date().addingTimeInterval(3600))
    _ = try store.createLedger(name: "第三本", currency: "CNY")
    try store.setBillingAccess(proExpiresAt: Date().addingTimeInterval(-1))
    #expect(try !store.hasProAccess())
    #expect(try store.ownedActiveLedgers().count == 3)
    _ = try store.createExpense(ExpenseDraft(ledgerId: ledger.id, merchant: "午饭", occurredAt: Date(), currency: "CNY",
        lines: [LineDraft(name: "合计", amountMinor: 1200, consumers: [ConsumerDraft(me.id)])], payments: [PaymentDraft(me.id, amountMinor: 1200)]))
    #expect(throws: BillingAccessError.ledgerLimit) { try store.createLedger(name: "第四本", currency: "CNY") }
    // Remote merges keep already-created data, including offline overages.
    try peer.setBillingAccess(proExpiresAt: .distantFuture)
    _ = try peer.createLedger(name: "离线新建", currency: "CNY")
    _ = try store.applyRemote(peer.writer.read { try SyncAction.fetchAll($0) })
    #expect(try store.ownedActiveLedgers().count == 4)
}

@Test func completionMakesRecordsReadOnlyUntilReopened() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "旅行", currency: "CNY", myName: "我")
    var draft = ExpenseDraft(ledgerId: ledger.id, merchant: "午饭", occurredAt: Date(), currency: "CNY",
        lines: [LineDraft(name: "合计", amountMinor: 1200, consumers: [ConsumerDraft(me.id)])], payments: [PaymentDraft(me.id, amountMinor: 1200)])
    let expense = try store.createExpense(draft)
    let other = try store.addParticipant(ledgerId: ledger.id, name: "Other")
    let plan = try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .sight, title: "Park"))
    try store.archiveLedger(id: ledger.id)
    let actions = try store.writer.read { try SyncAction.fetchCount($0) }
    #expect(try store.writer.read { try LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) })
    #expect(throws: BillingAccessError.ledgerCompleted) { try store.createExpense(draft) }
    #expect(throws: BillingAccessError.ledgerCompleted) { try store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .sight, title: "公园")) }
    draft.merchant = "午饭修正"
    #expect(throws: BillingAccessError.ledgerCompleted) { try store.updateExpense(id: expense.id, draft, expectedVersion: expense.version) }
    #expect(throws: BillingAccessError.ledgerCompleted) { try store.deleteExpense(id: expense.id) }
    #expect(throws: BillingAccessError.ledgerCompleted) { try store.setPlanCanceled(id: plan.id, true) }
    #expect(throws: BillingAccessError.ledgerCompleted) { try store.addParticipant(ledgerId: ledger.id, name: "New") }
    #expect(throws: BillingAccessError.ledgerCompleted) { try store.setLedgerDates(id: ledger.id, startsOn: "2026-10-01", endsOn: "2026-10-05") }
    #expect(throws: BillingAccessError.ledgerCompleted) { try store.recordTransfer(ledgerId: ledger.id, from: me.id, to: other.id, amount: Money(minor: 100, currency: "CNY")) }
    #expect(try store.editableExpense(id: expense.id).draft.merchant == "午饭")
    #expect(try store.writer.read { try SyncAction.fetchCount($0) } == actions)
    // Cloud analysis must still be able to read the completed ledger.
    let read = try store.cloudLedgerRead(method: "ledgerFacts", arguments: JSONEncoder().encode([ledger.id.description]))
    #expect(read.requirements.map(\.ledgerId) == [ledger.id.description])
    // Global profile changes must not mutate historical participant records or fail.
    try store.setProfileAvatar("new-avatar")
    #expect(try store.writer.read { try Participant.fetchOne($0, key: me.id)?.avatar } == me.avatar)
    try store.unarchiveLedger(id: ledger.id)
    #expect(try store.writer.read { try !LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) })
    _ = try store.updateExpense(id: expense.id, draft, expectedVersion: expense.version)
    #expect(try store.editableExpense(id: expense.id).draft.merchant == "午饭修正")
}

@Test func aiLedgerConfirmationChecksTheSameLimitAndKeepsThePendingCard() throws {
    let store = try LedgerStore.inMemory()
    _ = try store.createLedger(name: "日常", currency: "CNY", myName: "我")
    _ = try store.createLedger(name: "旅行", currency: "CNY")
    let conversation = try store.openConversation(scope: .home)
    let card = Message(id: EntityID(), conversationId: conversation.id, role: .assistant, text: "", status: .complete,
        createdAt: Date(), updatedAt: Date(), kind: .ledgerProposal,
        payload: #"{"name":"新旅行","currency":"CNY","members":[]}"#, proposalState: .pending)
    try store.writer.write { try card.insert($0) }
    #expect(throws: BillingAccessError.ledgerLimit) { try store.acceptLedgerProposal(messageId: card.id) }
    #expect(try store.writer.read { try Message.fetchOne($0, key: card.id)?.proposalState } == .pending)
}

@Test func lifetimeAccessNeedsNoExpiryAndEndsWhenCleared() throws {
    let store = try LedgerStore.inMemory()
    try store.setBillingAccess(proExpiresAt: nil, lifetime: true)
    #expect(try store.hasProAccess())
    _ = try store.createLedger(name: "一", currency: "CNY", myName: "我")
    _ = try store.createLedger(name: "二", currency: "CNY")
    _ = try store.createLedger(name: "三", currency: "CNY")
    try store.setBillingAccess(proExpiresAt: nil)
    #expect(try !store.hasProAccess())
    #expect(throws: BillingAccessError.ledgerLimit) { try store.createLedger(name: "四", currency: "CNY") }
}
