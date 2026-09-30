import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private func net(_ store: LedgerStore, _ ledger: EntityID) throws -> [EntityID: Int64] {
    let balances = try store.writer.read { try LedgerStore.fetchBalances($0, ledgerId: ledger) }
    return Dictionary(uniqueKeysWithValues: balances.map { ($0.participantId, $0.netMinor) })
}

@Test func editDeleteAndRestoreKeepBalancesConsistent() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "L", currency: "JPY", myName: "innei")
    let white = try store.addParticipant(ledgerId: ledger.id, name: "willow")
    let expense = try store.createExpense(ExpenseDraft(
        ledgerId: ledger.id, merchant: "麵屋優光", occurredAt: Date(), currency: "JPY",
        lines: [
            LineDraft(name: "鶏白湯", amountMinor: 1250, consumers: [ConsumerDraft(me.id)]),
            LineDraft(name: "淡竹", amountMinor: 900, consumers: [ConsumerDraft(white.id)]),
            LineDraft(name: "餃子", amountMinor: 430, consumers: [ConsumerDraft(me.id), ConsumerDraft(white.id)]),
        ],
        payments: [PaymentDraft(me.id, amountMinor: 2580)]
    ))
    #expect(try net(store, ledger.id)[white.id] == -1115)

    var editable = try store.editableExpense(id: expense.id)
    #expect(editable.draft.lines.map(\.name) == ["鶏白湯", "淡竹", "餃子"])
    #expect(editable.draft.lines[2].consumers.count == 2)
    let original = editable
    editable.draft.merchant = "麵屋優光 四条"
    editable.draft.payments = [PaymentDraft(white.id, amountMinor: 2580)]
    let version = try store.updateExpense(id: expense.id, editable.draft, expectedVersion: editable.version)
    #expect(try net(store, ledger.id)[me.id] == -1465)
    #expect(throws: ExpenseStoreError.versionConflict) {
        try store.updateExpense(id: expense.id, original.draft, expectedVersion: original.version)
    }

    try store.updateExpense(id: expense.id, original.draft, expectedVersion: version)
    #expect(try net(store, ledger.id)[white.id] == -1115)

    try store.deleteExpense(id: expense.id)
    #expect(try net(store, ledger.id).values.allSatisfy { $0 == 0 })
    #expect(try store.writer.read { try LedgerStore.fetchLedgerRows($0, ledgerId: ledger.id) }.isEmpty)
    #expect(throws: ExpenseStoreError.notFound) { try store.editableExpense(id: expense.id) }

    try store.restoreExpense(id: expense.id)
    #expect(try net(store, ledger.id)[white.id] == -1115)
    #expect(try store.editableExpense(id: expense.id).draft.lines.map(\.amountMinor) == [1250, 900, 430])
}

@Test func expenseDetailReflectsReadOnlyStateWithoutChangingBalances() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "Read-only QA", currency: "CNY", myName: "QA")
    let expense = try store.createExpense(ExpenseDraft(
        ledgerId: ledger.id, merchant: "Dinner", occurredAt: Date(), currency: "CNY",
        lines: [LineDraft(name: "Dinner", amountMinor: 1200, consumers: [ConsumerDraft(me.id)])],
        payments: [PaymentDraft(me.id, amountMinor: 1200)]
    ))
    func detail() throws -> ExpenseDetail? {
        try store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: expense.id) }
    }
    #expect(try detail()?.isReadOnly == false)
    try store.markShared(ledgerId: ledger.id)
    #expect(try detail()?.isReadOnly == false)
    let before = try net(store, ledger.id)
    try store.setSyncState(ledgerId: ledger.id, .removed)
    #expect(try detail()?.isReadOnly == true)
    #expect(throws: SyncWriteError.ledgerReadOnly) { try store.deleteExpense(id: expense.id) }
    #expect(try detail()?.total.minor == 1200)
    #expect(try net(store, ledger.id) == before)
    try store.markShared(ledgerId: ledger.id)
    #expect(try detail()?.isReadOnly == false)
}

@Test func itemOwnershipEditsPersistAndRebuildPerItemShares() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, a) = try store.createLedger(name: "Item QA", currency: "CNY", myName: "A")
    let b = try store.addParticipant(ledgerId: ledger.id, name: "B")
    let proposal = try ExpenseProposal.decode(#"{"merchant":"晚餐","amount":"60","currency":"CNY","payer":"A","items":[{"name":"鸡腿","amount":"20","consumers":["A"]},{"name":"可乐","amount":"10","consumers":["B"]},{"name":"汤","amount":"30","consumers":["A","B"]}]}"#)
    let expense = try store.createExpense(proposal.draft(ledgerId: ledger.id, participants: [(a.id, "A"), (b.id, "B")]))
    func detail() throws -> ExpenseDetail {
        try #require(store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: expense.id) })
    }
    let before = try detail()
    #expect(before.lines.map(\.name) == ["鸡腿", "可乐", "汤"])
    #expect(before.shares.first { $0.participantId == a.id }?.owedMinor == 3500)
    #expect(before.shares.first { $0.participantId == b.id }?.owedMinor == 2500)
    #expect(before.lineShares.filter { $0.lineId == before.lines[2].id }.map(\.owedMinor) == [1500, 1500])
    #expect(try net(store, ledger.id)[b.id] == -2500)

    var edited = try store.editableExpense(id: expense.id)
    edited.draft.lines[2].consumers = [ConsumerDraft(b.id)]
    try store.updateExpense(id: expense.id, edited.draft, expectedVersion: edited.version)
    let after = try detail()
    #expect(after.shares.first { $0.participantId == a.id }?.owedMinor == 2000)
    #expect(after.shares.first { $0.participantId == b.id }?.owedMinor == 4000)
    #expect(after.lineShares.filter { $0.lineId == after.lines[2].id }.map(\.participantId) == [b.id])
    #expect(try store.editableExpense(id: expense.id).draft.lines[2].consumers.map(\.participantId) == [b.id])
    #expect(after.payments.map(\.amountMinor) == [6000])
    #expect(try net(store, ledger.id)[b.id] == -4000)

    edited = try store.editableExpense(id: expense.id)
    edited.draft.lines[0].consumers = []
    #expect(throws: (any Error).self) { try store.updateExpense(id: expense.id, edited.draft, expectedVersion: edited.version) }
    #expect(try detail() == after)
    #expect(try net(store, ledger.id)[b.id] == -4000)
}
