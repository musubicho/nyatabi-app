import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private func guestCard(_ store: LedgerStore, _ conversationId: EntityID, _ json: String) throws -> Message {
    try store.appendProposal(conversationId: conversationId, payload: json)
    return try #require(try store.writer.read { try Message.filter(Column("conversationId") == conversationId).order(Column("id").desc).fetchOne($0) })
}

private func guestDraft(_ ledger: Ledger, payer: EntityID, guest: GuestDraft, amount: Int64 = 3000) -> ExpenseDraft {
    ExpenseDraft(ledgerId: ledger.id, merchant: "晚饭", occurredAt: .now, currency: ledger.defaultCurrency,
                 lines: [LineDraft(name: "晚饭", amountMinor: amount, consumers: [ConsumerDraft(payer), ConsumerDraft(guest.id)])],
                 payments: [PaymentDraft(payer, amountMinor: amount)], newGuests: [guest])
}

@Test func guestCreationRollsBackWithTheExpenseAndIgnoresUnusedGuests() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "旅行", currency: "JPY", myName: "我")
    let guest = GuestDraft(name: " 小林 ")
    var draft = guestDraft(ledger, payer: me.id, guest: guest)
    draft.payments[0].amountMinor = 1
    let before = try actions(store).count
    #expect(throws: DomainError.self) { try store.createExpense(draft) }
    #expect(try store.participants(ledgerId: ledger.id).map(\.id) == [me.id])
    #expect(try actions(store).count == before)
    draft.payments[0].amountMinor = 3000
    draft.newGuests.append(GuestDraft(name: "没来的人"))
    let expense = try store.createExpense(draft)
    let people = try store.participants(ledgerId: ledger.id)
    #expect(people.count == 2 && people.last?.name == "小林" && people.last?.isGuest == true)
    #expect(try store.editableExpense(id: expense.id).draft.lines[0].consumers.map(\.participantId) == [me.id, guest.id])
}

@Test func proposalsIncludeGuestsOnlyWhenExplicitAndReuseThemAfterConfirmation() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "旅行", currency: "JPY", myName: "我")
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let json = #"{"merchant":"晚饭","amount":"3000","currency":"JPY","payer":"我","guests":["小林"],"consumers":["我","小林"]}"#
    let card = try guestCard(store, conversation.id, json)
    #expect(try store.participants(ledgerId: ledger.id).count == 1)
    let first = try store.acceptProposal(messageId: card.id, ledgerId: ledger.id)
    let guest = try #require(try store.participants(ledgerId: ledger.id).first(where: \.isGuest))
    #expect(try store.editableExpense(id: first.id).draft.lines[0].consumers.count == 2)
    let ordinary = try ExpenseProposal.decode(#"{"merchant":"门票","amount":"1000","currency":"JPY","payer":"我"}"#)
    #expect(try ordinary.draft(ledgerId: ledger.id, participants: store.participants(ledgerId: ledger.id)).lines[0].consumers.map(\.participantId) == [me.id])
    let repeated = try guestCard(store, conversation.id, json)
    let second = try store.acceptProposal(messageId: repeated.id, ledgerId: ledger.id)
    #expect(try store.participants(ledgerId: ledger.id).count == 2)
    #expect(try store.editableExpense(id: second.id).draft.lines[0].consumers.map(\.participantId) == [me.id, guest.id])
    #expect(throws: ProposalError.notPending(.proposalCard)) { try store.acceptProposal(messageId: repeated.id, ledgerId: ledger.id) }
    let dismissed = try guestCard(store, conversation.id, json.replacingOccurrences(of: "小林", with: "小雨"))
    try store.dismissProposal(messageId: dismissed.id)
    #expect(try store.participants(ledgerId: ledger.id).count == 2)
}

@Test func guestPayerDoesNotBecomeAConsumerAndCanSettleNormally() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "旅行", currency: "JPY", myName: "我")
    let proposal = try ExpenseProposal.decode(#"{"merchant":"请客","amount":"3000","currency":"JPY","payer":"小林","guests":["小林"]}"#)
    let expense = try store.createExpense(proposal.draft(ledgerId: ledger.id, participants: [me]))
    let guest = try #require(try store.participants(ledgerId: ledger.id).first(where: \.isGuest))
    #expect(try store.editableExpense(id: expense.id).draft.lines[0].consumers.map(\.participantId) == [me.id])
    let balances = try store.writer.read { try LedgerStore.fetchSettlement($0, ledgerId: ledger.id) }
    #expect(balances.rows.first { $0.participantId == guest.id }?.net.minor == 3000)
    try store.recordTransfer(ledgerId: ledger.id, from: me.id, to: guest.id, amount: Money(minor: 3000, currency: "JPY"))
    #expect(try store.writer.read { try LedgerStore.fetchSettlement($0, ledgerId: ledger.id).transfers.isEmpty })
    #expect(try store.participants(ledgerId: ledger.id).first { $0.id == guest.id }?.isGuest == true)
}

@Test func guestPromotionAndAccountClaimPreserveOldSplitsAndSync() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "旅行", currency: "JPY", startsOn: "2099-01-01", endsOn: "2099-01-03", myName: "我")
    let guest = GuestDraft(name: "小林")
    let expense = try store.createExpense(guestDraft(ledger, payer: me.id, guest: guest))
    let copy = try replica(of: store)
    #expect(try copy.participants(ledgerId: ledger.id).first { $0.id == guest.id }?.isGuest == true)
    try copy.claim(ledgerId: ledger.id, participantId: guest.id)
    #expect(try copy.participants(ledgerId: ledger.id).first { $0.id == guest.id }?.isGuest == true)
    let unclaimed = try store.unclaimedParticipants(ledgerId: ledger.id)
    #expect(!TripChecklist(ledger: ledger, plans: [], unclaimed: unclaimed, othersJoined: false, dismissed: [], now: .now).items.contains(.invite))
    let old = try store.editableExpense(id: expense.id)
    var edited = old.draft
    edited.note = "保留来宾"
    try store.updateExpense(id: expense.id, edited, expectedVersion: old.version)
    #expect(try store.editableExpense(id: expense.id).draft.lines == old.draft.lines)
    try store.setParticipantGuest(id: guest.id, isGuest: false)
    let ordinary = try ExpenseProposal.decode(#"{"merchant":"门票","amount":"1000","currency":"JPY","payer":"我"}"#)
    #expect(try ordinary.draft(ledgerId: ledger.id, participants: store.participants(ledgerId: ledger.id)).lines[0].consumers.count == 2)
    let updated = try replica(of: store)
    #expect(try updated.participants(ledgerId: ledger.id).first { $0.id == guest.id }?.isGuest == false)
    #expect(try updated.editableExpense(id: expense.id).draft.lines == old.draft.lines)
}

@Test func separatelyPreparedDraftsReuseTheSameGuestAndNamesMustBeUnambiguous() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "旅行", currency: "JPY", myName: "我")
    let firstGuest = GuestDraft(name: "小林")
    try store.createExpense(guestDraft(ledger, payer: me.id, guest: firstGuest))
    let second = try store.createExpense(guestDraft(ledger, payer: me.id, guest: GuestDraft(name: "小林")))
    #expect(try store.participants(ledgerId: ledger.id).count == 2)
    #expect(try store.editableExpense(id: second.id).draft.lines[0].consumers.last?.participantId == firstGuest.id)
    try store.addParticipant(ledgerId: ledger.id, name: "小林")
    let proposal = try ExpenseProposal.decode(#"{"merchant":"晚饭","amount":"1000","currency":"JPY","payer":"我","consumers":["小林"]}"#)
    #expect(throws: ProposalError.ambiguousMember("小林")) { try proposal.draft(ledgerId: ledger.id, participants: store.participants(ledgerId: ledger.id)) }
    let unused = try ExpenseProposal.decode(#"{"merchant":"晚饭","amount":"1000","currency":"JPY","payer":"我","consumers":["我"],"guests":["小雨"]}"#)
    #expect(throws: ProposalError.unusedGuest("小雨")) { try unused.draft(ledgerId: ledger.id, participants: store.participants(ledgerId: ledger.id)) }
}
