import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private func dinner(_ store: LedgerStore) throws -> (EntityID, Participant, Participant, Expense) {
    let (ledger, me) = try store.createLedger(name: "Osaka", currency: "JPY", members: ["neko"], myName: "innei")
    let neko = try #require(try store.participants(ledgerId: ledger.id).first { $0.name == "neko" })
    let expense = try store.createExpense(QuickExpense.draft(ledgerId: ledger.id, payer: neko.id, participants: [me.id, neko.id],
                                                             amountMinor: 6400, currency: "JPY", category: "food", title: "Ichiran", occurredAt: Date()))
    return (ledger.id, me, neko, expense)
}

@Suite struct ReimbursementStoreTests {
    @Test func markingMyShareReimbursedSyncsOneRowAndClearingDeletesIt() throws {
        let store = try LedgerStore.inMemory()
        let (_, me, _, expense) = try dinner(store)

        try store.setMyReimbursement(expenseId: expense.id, amountMinor: 3200)
        #expect(try store.reimbursements(expenseId: expense.id) == [me.id: 3200])
        let rows = try store.writer.read { try ExpenseReimbursement.fetchAll($0) }
        #expect(rows.count == 1 && rows[0].currency == "JPY" && rows[0].participantId == me.id)
        #expect(try actions(store).last?.entity == .expenseReimbursement)

        try store.setMyReimbursement(expenseId: expense.id, amountMinor: 2000)
        #expect(try store.reimbursements(expenseId: expense.id) == [me.id: 2000])
        #expect(try store.writer.read { try ExpenseReimbursement.fetchCount($0) } == 1)

        try store.setMyReimbursement(expenseId: expense.id, amountMinor: nil)
        #expect(try store.reimbursements(expenseId: expense.id).isEmpty)
        #expect(try store.writer.read { try ExpenseReimbursement.fetchOne($0)?.deletedAt } != nil)
    }

    @Test func movingTheBillToAnotherLedgerKeepsMyReimbursement() throws {
        let store = try LedgerStore.inMemory()
        let (_, _, _, expense) = try dinner(store)
        let (tokyo, _) = try store.createLedger(name: "Tokyo", currency: "JPY", members: ["neko"], myName: "innei")
        try store.setMyReimbursement(expenseId: expense.id, amountMinor: 3200)
        let moved = try store.moveExpense(id: expense.id, to: tokyo.id)
        let targetMe = try #require(try store.myParticipantId(ledgerId: tokyo.id))
        #expect(try store.reimbursements(expenseId: moved.newId) == [targetMe: 3200])
    }

    @Test func aReimbursementCannotExceedMyShare() throws {
        let store = try LedgerStore.inMemory()
        let (_, _, _, expense) = try dinner(store)
        #expect(throws: DomainError.invalidAmount) { try store.setMyReimbursement(expenseId: expense.id, amountMinor: 3201) }
        #expect(throws: DomainError.invalidAmount) { try store.setMyReimbursement(expenseId: expense.id, amountMinor: -1) }
    }

    @Test func aShareThatShrinksClampsTheReimbursementWhenRead() throws {
        let store = try LedgerStore.inMemory()
        let (_, me, neko, expense) = try dinner(store)
        try store.setMyReimbursement(expenseId: expense.id, amountMinor: 3200)
        let editable = try store.editableExpense(id: expense.id)
        var draft = editable.draft
        draft.lines[0].amountMinor = 4000
        draft.payments = [PaymentDraft(neko.id, amountMinor: 4000)]
        try store.updateExpense(id: expense.id, draft, expectedVersion: editable.version)
        #expect(try store.reimbursements(expenseId: expense.id) == [me.id: 2000])
        #expect(try store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: expense.id) }?.reimbursements == [me.id: 2000])
    }

    @Test func someoneWithoutAMemberInTheLedgerCannotMarkAReimbursement() throws {
        let owner = try LedgerStore.inMemory()
        let (_, _, _, expense) = try dinner(owner)
        let stranger = try LedgerStore(writer: owner.writer, actorId: EntityID())
        #expect(throws: ExpenseStoreError.notFound(.reimbursement)) { try stranger.setMyReimbursement(expenseId: expense.id, amountMinor: 100) }
    }

    @Test func aRemoteReimbursementMaterializesOnAnotherDevice() throws {
        let a = try LedgerStore.inMemory()
        let (_, me, _, expense) = try dinner(a)
        try a.setMyReimbursement(expenseId: expense.id, amountMinor: 1200)
        let b = try replica(of: a)
        #expect(try b.reimbursements(expenseId: expense.id) == [me.id: 1200])
        #expect(try syncState(b) == syncState(a))
    }
}
