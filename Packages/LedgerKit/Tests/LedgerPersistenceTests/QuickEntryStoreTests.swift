import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

@Test func aQuickEntryIsAManualExpenseWithAnAcceptedCardThatOpensIt() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "L", currency: "JPY", myName: "innei")
    let neko = try store.addParticipant(ledgerId: ledger.id, name: "neko")
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let card = ExpenseProposal(merchant: "鳗鱼饭", amount: "3800", currency: "JPY", payer: "innei", consumers: ["innei", "neko"], category: "food")
    let draft = try card.draft(ledgerId: ledger.id, participants: store.participants(ledgerId: ledger.id))

    let (messageId, expense) = try store.recordQuickEntry(draft, card: card, conversationId: conversation.id)

    #expect(expense.source == .manual)
    #expect(expense.category == "food")
    #expect(expense.merchant == "鳗鱼饭")
    let editable = try store.editableExpense(id: expense.id)
    #expect(editable.draft.totalMinor == 3800)
    #expect(Set(editable.draft.lines.flatMap { $0.consumers.map(\.participantId) }) == Set([neko.id, try #require(editable.draft.payments.first?.participantId)]))
    let message = try #require(try store.writer.read { try Message.fetchOne($0, key: messageId.description) })
    #expect(message.kind == .proposal)
    #expect(message.proposalState == .accepted)
    #expect(message.expenseId == expense.id)
    #expect(message.conversationId == conversation.id)
    #expect(try ExpenseProposal.decode(message.payload ?? "").merchant == "鳗鱼饭")
}

@Test func undoingAQuickEntryDeletesTheExpenseAndItsCard() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "L", currency: "JPY", myName: "innei")
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let card = ExpenseProposal(merchant: "拉面", amount: "1100", currency: "JPY", payer: "innei", consumers: nil, category: nil)
    let draft = try card.draft(ledgerId: ledger.id, participants: store.participants(ledgerId: ledger.id))
    let (messageId, expense) = try store.recordQuickEntry(draft, card: card, conversationId: conversation.id)

    try store.undoQuickEntry(messageId: messageId)

    let (deletedAt, messages) = try store.writer.read { db in
        (try Expense.fetchOne(db, key: expense.id.description)?.deletedAt, try Message.fetchCount(db))
    }
    #expect(deletedAt != nil)
    #expect(messages == 0)
}
