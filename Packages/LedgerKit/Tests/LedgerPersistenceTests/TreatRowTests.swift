import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

@Test func rowsCountTreatedPeopleAsPresentAndNameTheTreater() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "我")
    let zhou = try store.addParticipant(ledgerId: ledger.id, name: "小周")
    let lin = try store.addParticipant(ledgerId: ledger.id, name: "小林")
    let present = [me.id, zhou.id, lin.id]
    func expense(_ merchant: String, _ consumers: [ConsumerDraft], at offset: TimeInterval) throws -> Expense {
        try store.createExpense(ExpenseDraft(
            ledgerId: ledger.id, merchant: merchant, occurredAt: Date().addingTimeInterval(offset), currency: "JPY",
            lines: [LineDraft(name: merchant, amountMinor: 900, consumers: consumers)],
            payments: [PaymentDraft(me.id, amountMinor: 900)]
        ))
    }
    let treat = try expense("鳥貴族", try #require(TreatShape.consumers(present: present, by: zhou.id, treated: nil)), at: 0)
    try expense("午饭", try #require(TreatShape.consumers(present: present, by: me.id, treated: [lin.id])), at: -60)
    try expense("咖啡", [ConsumerDraft(me.id)], at: -120)
    let candidate = Candidate(name: "鳥貴族 那覇店", latitude: 26.2, longitude: 127.7, providerId: "p1", category: "food")
    try store.setExpensePlace(expenseId: treat.id, candidate: candidate)

    let rows = try store.writer.read { try LedgerStore.fetchLedgerRows($0, ledgerId: ledger.id) }
    let byMerchant = Dictionary(uniqueKeysWithValues: rows.map { ($0.merchant, $0) })
    #expect(byMerchant["鳥貴族"]?.presentCount == 3)
    #expect(byMerchant["鳥貴族"]?.consumerCount == 1)
    #expect(byMerchant["鳥貴族"]?.treaterName == "小周")
    #expect(byMerchant["午饭"]?.presentCount == 3)
    #expect(byMerchant["午饭"]?.treaterName == nil)
    #expect(byMerchant["咖啡"]?.presentCount == 1)
    #expect(byMerchant["咖啡"]?.treaterName == nil)

    let ref = try #require(try store.writer.read { try LedgerStore.fetchMapPins($0, ledgerId: ledger.id) }.first?.expenses.first)
    #expect(ref.presentCount == 3)
    #expect(ref.treaterName == "小周")
}

@Test func expenseDetailListsTreatedPeopleWhoOweNothing() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "我")
    let zhou = try store.addParticipant(ledgerId: ledger.id, name: "小周")
    let lin = try store.addParticipant(ledgerId: ledger.id, name: "小林")
    let consumers = try #require(TreatShape.consumers(present: [me.id, zhou.id, lin.id], by: me.id, treated: [lin.id]))
    let expense = try store.createExpense(ExpenseDraft(
        ledgerId: ledger.id, merchant: "午饭", occurredAt: Date(), currency: "JPY",
        lines: [LineDraft(name: "午饭", amountMinor: 900, consumers: consumers)],
        payments: [PaymentDraft(me.id, amountMinor: 900)]
    ))
    let detail = try #require(try store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: expense.id) })
    #expect(detail.shares.map(\.participantName) == ["我", "小周"])
    #expect(detail.treated.map(\.participantName) == ["小林"])
    #expect(detail.treated.allSatisfy { $0.owedMinor == 0 })
}

@Test func zeroExactShareIsNotATreat() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "冲绳", currency: "JPY", myName: "我")
    let lin = try store.addParticipant(ledgerId: ledger.id, name: "小林")
    let expense = try store.createExpense(ExpenseDraft(
        ledgerId: ledger.id, merchant: "门票", occurredAt: Date(), currency: "JPY",
        lines: [LineDraft(name: "门票", amountMinor: 900, splitRule: .exact, consumers: [ConsumerDraft(me.id, exactMinor: 900), ConsumerDraft(lin.id, exactMinor: 0)])],
        payments: [PaymentDraft(me.id, amountMinor: 900)]
    ))
    let detail = try #require(try store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: expense.id) })
    #expect(detail.treated.isEmpty)
}
