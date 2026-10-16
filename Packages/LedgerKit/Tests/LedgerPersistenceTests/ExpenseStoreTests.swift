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
    #expect(throws: ExpenseStoreError.notFound(.edit)) { try store.editableExpense(id: expense.id) }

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
    let expense = try store.createExpense(proposal.draft(ledgerId: ledger.id, participants: [a, b]))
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

@Test func cardCashbackAndIncludedTaxSurviveEditsAndCashbackCanBeSetLater() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "L", currency: "JPY", myName: "nuka")
    var draft = ExpenseDraft(
        ledgerId: ledger.id, merchant: "ローソン", occurredAt: Date(), currency: "JPY",
        lines: [LineDraft(name: "ローソン", amountMinor: 606, consumers: [ConsumerDraft(me.id)])],
        payments: [PaymentDraft(me.id, amountMinor: 606, method: "card", cardNetwork: .jcb, cardLast4: "8812")]
    )
    draft.includedTaxMinor = 51
    let expense = try store.createExpense(draft)

    let version = try store.setCashback(expenseId: expense.id, participantId: me.id, cashback: Money(minor: 300, currency: "CNY"))
    var editable = try store.editableExpense(id: expense.id)
    #expect(editable.version == version)
    #expect(editable.draft.includedTaxMinor == 51)
    #expect(editable.draft.payments.first?.cardNetwork == .jcb)
    #expect(editable.draft.payments.first?.cardLast4 == "8812")
    #expect(editable.draft.payments.first?.cashback == Money(minor: 300, currency: "CNY"))

    editable.draft.merchant = "ローソン 四条"
    try store.updateExpense(id: expense.id, editable.draft, expectedVersion: editable.version)
    #expect(try store.editableExpense(id: expense.id).draft.payments.first?.cashback == Money(minor: 300, currency: "CNY"))

    try store.setCashback(expenseId: expense.id, participantId: me.id, cashback: nil)
    #expect(try store.editableExpense(id: expense.id).draft.payments.first?.cashback == nil)
}

@Test func recentCardsAreThePayersLatestDistinctCardsAcrossTheirLedgers() throws {
    let store = try LedgerStore.inMemory()
    let (kyoto, me) = try store.createLedger(name: "京都", currency: "JPY", myName: "nuka")
    let (tokyo, meAgain) = try store.createLedger(name: "東京", currency: "JPY", myName: "nuka")
    let friend = try store.addParticipant(ledgerId: tokyo.id, name: "willow")
    func pay(_ ledger: EntityID, _ payer: EntityID, _ network: CardNetwork?, _ last4: String?, daysAgo: Double) throws {
        try store.createExpense(ExpenseDraft(
            ledgerId: ledger, merchant: "x", occurredAt: Date().addingTimeInterval(-daysAgo * 86400), currency: "JPY",
            lines: [LineDraft(name: "x", amountMinor: 100, consumers: [ConsumerDraft(payer)])],
            payments: [PaymentDraft(payer, amountMinor: 100, method: last4 == nil ? "cash" : "card", cardNetwork: network, cardLast4: last4)]
        ))
    }
    try pay(kyoto.id, me.id, .visa, "1234", daysAgo: 9)
    try pay(kyoto.id, me.id, .jcb, "8812", daysAgo: 5)
    try pay(tokyo.id, meAgain.id, .visa, "1234", daysAgo: 1)
    try pay(tokyo.id, meAgain.id, nil, "0007", daysAgo: 3)
    try pay(tokyo.id, meAgain.id, nil, nil, daysAgo: 0)
    try pay(kyoto.id, me.id, .amex, "3005", daysAgo: 20)
    try pay(tokyo.id, friend.id, .mastercard, "5555", daysAgo: 0)

    let cards = try store.writer.read { try LedgerStore.fetchRecentCards($0, participantId: meAgain.id) }
    #expect(cards == [
        PaymentCard(network: .visa, last4: "1234"),
        PaymentCard(network: nil, last4: "0007"),
        PaymentCard(network: .jcb, last4: "8812"),
    ])
    #expect(try store.writer.read { try LedgerStore.fetchRecentCards($0, participantId: friend.id) } == [PaymentCard(network: .mastercard, last4: "5555")])
}

@Test func expenseDetailShowsTheCardCashbackAndAllTax() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "L", currency: "JPY", myName: "nuka")
    var draft = ExpenseDraft(
        ledgerId: ledger.id, merchant: "鳥貴族", occurredAt: Date(), currency: "JPY",
        lines: [
            LineDraft(name: "焼き鳥", amountMinor: 2500, consumers: [ConsumerDraft(me.id)]),
            LineDraft(kind: .tax, name: "Tax", amountMinor: 250, splitRule: .proportional),
        ],
        payments: [PaymentDraft(me.id, amountMinor: 2750, method: "card", cardNetwork: .visa, cardLast4: "1234")]
    )
    draft.includedTaxMinor = 10
    let expense = try store.createExpense(draft)
    try store.setCashback(expenseId: expense.id, participantId: me.id, cashback: Money(minor: 1500, currency: "CNY"))

    let detail = try #require(try store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: expense.id) })
    let payment = try #require(detail.payments.first)
    #expect(payment.participantId == me.id)
    #expect(payment.cardNetwork == .visa)
    #expect(payment.cardLast4 == "1234")
    #expect(payment.cashback == Money(minor: 1500, currency: "CNY"))
    #expect(detail.tax == Money(minor: 260, currency: "JPY"))
}
