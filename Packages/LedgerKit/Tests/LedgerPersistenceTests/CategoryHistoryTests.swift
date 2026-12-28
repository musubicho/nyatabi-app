import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private struct History {
    let store: LedgerStore
    let ledger: Ledger
    let me: Participant

    init() throws {
        store = try LedgerStore.inMemory()
        (ledger, me) = try store.createLedger(name: "大阪", currency: "JPY", settlementCurrency: "CNY", myName: "我")
    }

    @discardableResult
    func expense(_ merchant: String, category: String?, in ledger: Ledger? = nil) throws -> Expense {
        let ledger = ledger ?? self.ledger
        let payer = ledger.id == self.ledger.id ? me.id : try store.participants(ledgerId: ledger.id)[0].id
        return try store.createExpense(ExpenseDraft(
            ledgerId: ledger.id, merchant: merchant, category: category, occurredAt: Date(timeIntervalSince1970: 1_790_000_000), currency: "JPY",
            lines: [LineDraft(name: merchant, amountMinor: 500, consumers: [ConsumerDraft(payer)])], payments: [PaymentDraft(payer, amountMinor: 500)]
        ))
    }

    func last(_ merchant: String) throws -> String? {
        try store.writer.read { try LedgerStore.fetchLastCategory($0, merchant: merchant) }
    }
}

@Test func lastCategoryIsTheNewestForTheSameMerchant() throws {
    let h = try History()
    try h.expense("Starbucks", category: "drinks")
    try h.expense("starbucks ", category: "desserts")
    try h.expense("Starbucks Reserve", category: "food")
    #expect(try h.last("  STARBUCKS") == "desserts")
    #expect(try h.last("Starbucks Reserve") == "food")
}

@Test func lastCategoryComesFromOtherLedgersToo() throws {
    let h = try History()
    let (kyoto, _) = try h.store.createLedger(name: "京都", currency: "JPY", settlementCurrency: "CNY", myName: "我")
    try h.expense("一兰", category: "food", in: kyoto)
    #expect(try h.last("一兰") == "food")
}

@Test func lastCategorySkipsDeletedAndUncategorizedExpenses() throws {
    let h = try History()
    try h.expense("ICOCA", category: "transit")
    let deleted = try h.expense("ICOCA", category: "shopping")
    try h.store.deleteExpense(id: deleted.id)
    try h.expense("ICOCA", category: nil)
    #expect(try h.last("ICOCA") == "transit")
    #expect(try h.last("没记过") == nil)
    #expect(try h.last("  ") == nil)
}
