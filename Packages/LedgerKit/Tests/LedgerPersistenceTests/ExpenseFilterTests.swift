import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private struct Fixture {
    let store: LedgerStore
    let ledger: Ledger
    let me: Participant
    let lin: Participant
    let cat: Participant

    init() throws {
        store = try LedgerStore.inMemory()
        let (ledger, me) = try store.createLedger(name: "关西", currency: "JPY", settlementCurrency: "CNY", myName: "我")
        self.ledger = ledger
        self.me = me
        lin = try store.addParticipant(ledgerId: ledger.id, name: "小林")
        cat = try store.addParticipant(ledgerId: ledger.id, name: "阿猫")
    }

    @discardableResult
    func expense(_ merchant: String, _ amount: Int64, currency: String = "JPY", category: String? = nil, payer: Participant,
                 consumers: [Participant], at date: Date = Date(timeIntervalSince1970: 1_790_000_000), timeZone: String = "Asia/Tokyo") throws -> Expense {
        try store.createExpense(ExpenseDraft(
            ledgerId: ledger.id, merchant: merchant, category: category, occurredAt: date, timeZone: timeZone, currency: currency,
            lines: [LineDraft(name: merchant, amountMinor: amount, consumers: consumers.map { ConsumerDraft($0.id) })],
            payments: [PaymentDraft(payer.id, amountMinor: amount)]
        ))
    }

    func rows() throws -> [LedgerRow] {
        try store.writer.read { try LedgerStore.fetchLedgerRows($0, ledgerId: ledger.id) }
    }

    func merchants(_ filter: ExpenseFilter, me: EntityID? = nil) throws -> Set<String> {
        Set(try rows().filter { filter.matches($0, me: me) }.map(\.merchant))
    }
}

@Test func ledgerRowsExposePayerAndConsumerIds() throws {
    let f = try Fixture()
    try f.expense("拉面", 3000, payer: f.lin, consumers: [f.me, f.lin])
    try f.store.recordTransfer(ledgerId: f.ledger.id, from: f.cat.id, to: f.me.id, amount: Money(minor: 30000, currency: "CNY"))
    let rows = try f.rows()
    let expense = try #require(rows.first { $0.kind == .expense })
    #expect(expense.payerIds == [f.lin.id])
    #expect(Set(expense.consumerIds) == [f.me.id, f.lin.id])
    let transfer = try #require(rows.first { $0.kind == .transfer })
    #expect(transfer.payerIds == [f.cat.id])
    #expect(Set(transfer.consumerIds) == [f.cat.id, f.me.id])
}

@Test func memberFilterAndsGroupsAndOrsWithinGroup() throws {
    let f = try Fixture()
    try f.expense("拉面", 3000, payer: f.lin, consumers: [f.me, f.lin])
    try f.expense("电车", 1000, payer: f.me, consumers: [f.me, f.lin, f.cat])
    try f.expense("手信", 2000, payer: f.cat, consumers: [f.cat])
    try f.store.recordTransfer(ledgerId: f.ledger.id, from: f.cat.id, to: f.lin.id, amount: Money(minor: 100, currency: "CNY"))

    var filter = ExpenseFilter()
    filter.payers = [f.lin.id]
    #expect(try f.merchants(filter) == ["拉面"])
    filter.payers = [f.lin.id, f.me.id]
    #expect(try f.merchants(filter) == ["拉面", "电车"])

    filter = ExpenseFilter()
    filter.consumers = [f.cat.id]
    #expect(try f.merchants(filter) == ["电车", "手信", "阿猫 → 小林"])

    filter.payers = [f.me.id]
    #expect(try f.merchants(filter) == ["电车"])
}

@Test func categoryFilterMatchesUncategorizedAndExcludesTransfers() throws {
    let f = try Fixture()
    try f.expense("拉面", 3000, category: "餐饮", payer: f.me, consumers: [f.me])
    try f.expense("电车", 1000, category: "交通", payer: f.me, consumers: [f.me])
    try f.expense("杂项", 500, payer: f.me, consumers: [f.me])
    try f.expense("空白", 500, category: "", payer: f.me, consumers: [f.me])
    try f.store.recordTransfer(ledgerId: f.ledger.id, from: f.cat.id, to: f.me.id, amount: Money(minor: 100, currency: "CNY"))

    var filter = ExpenseFilter()
    filter.categories = ["餐饮", "交通"]
    #expect(try f.merchants(filter) == ["拉面", "电车"])
    filter.categories = [ExpenseFilter.uncategorized]
    #expect(try f.merchants(filter) == ["杂项", "空白"])
}

@Test func dayFilterUsesRowTimeZoneAndStartDate() throws {
    let f = try Fixture()
    let lateNightTokyo = ISO8601DateFormatter().date(from: "2026-09-26T16:30:00Z")!
    try f.expense("深夜拉面", 1000, payer: f.me, consumers: [f.me], at: lateNightTokyo)
    try f.expense("早饭", 800, payer: f.me, consumers: [f.me], at: ISO8601DateFormatter().date(from: "2026-09-26T23:00:00Z")!)
    try f.expense("傍晚", 800, payer: f.me, consumers: [f.me], at: ISO8601DateFormatter().date(from: "2026-09-26T08:00:00Z")!)

    var filter = ExpenseFilter()
    filter.day = DateComponents(year: 2026, month: 9, day: 27)
    #expect(try f.merchants(filter) == ["深夜拉面", "早饭"])
    let row = try #require(try f.rows().first { $0.merchant == "深夜拉面" })
    #expect(row.day == DateComponents(year: 2026, month: 9, day: 27))
}

@Test func mineOnlyMatchesPayerOrConsumerAndIgnoresMissingMe() throws {
    let f = try Fixture()
    try f.expense("我付的", 1000, payer: f.me, consumers: [f.lin])
    try f.expense("我吃的", 1000, payer: f.lin, consumers: [f.me, f.lin])
    try f.expense("无关", 1000, payer: f.lin, consumers: [f.cat])
    try f.store.recordTransfer(ledgerId: f.ledger.id, from: f.cat.id, to: f.me.id, amount: Money(minor: 100, currency: "CNY"))

    var filter = ExpenseFilter()
    filter.mineOnly = true
    #expect(try f.merchants(filter, me: f.me.id) == ["我付的", "我吃的", "阿猫 → 我"])
    #expect(try f.merchants(filter, me: nil).count == 4)
}

@Test func searchMatchesMerchantPlaceAndPayerCaseInsensitively() throws {
    let f = try Fixture()
    try f.expense("% Arabica", 1000, payer: f.cat, consumers: [f.cat])
    try f.expense("拉面", 1000, payer: f.lin, consumers: [f.lin])

    var filter = ExpenseFilter()
    filter.query = "  arabica "
    #expect(try f.merchants(filter) == ["% Arabica"])
    filter.query = "小林"
    #expect(try f.merchants(filter) == ["拉面"])
    filter.query = "   "
    #expect(!filter.isActive)
    #expect(try f.merchants(filter).count == 2)
}

@Test func summaryConvertsExpensesOnlyAndReportsMissingRates() throws {
    let f = try Fixture()
    try f.expense("拉面", 1000, payer: f.me, consumers: [f.me])
    try f.expense("奶茶", 1500, currency: "CNY", payer: f.me, consumers: [f.me])
    try f.expense("衬衫", 2000, currency: "USD", payer: f.me, consumers: [f.me])
    try f.store.recordTransfer(ledgerId: f.ledger.id, from: f.cat.id, to: f.me.id, amount: Money(minor: 100, currency: "CNY"))
    let rows = try f.rows()

    let cnyOnly = ExpenseFilter.summary(rows.filter { $0.currency == "CNY" }, rates: ["CNY": 1], target: "CNY")
    #expect(cnyOnly.count == 2)
    #expect(cnyOnly.total == Money(minor: 1500, currency: "CNY"))
    #expect(!cnyOnly.approximate)
    #expect(cnyOnly.missingRates.isEmpty)

    let all = ExpenseFilter.summary(rows, rates: ["CNY": 1, "JPY": Decimal(string: "0.05")!], target: "CNY")
    #expect(all.count == 4)
    #expect(all.total == Money(minor: 1500 + 5000, currency: "CNY"))
    #expect(all.approximate)
    #expect(all.missingRates == ["USD"])
}

@Test func statsExposeRatesIncludingSettlementCurrency() throws {
    let f = try Fixture()
    try f.store.setRates(ledgerId: f.ledger.id, ["JPY": Decimal(string: "0.048")!], source: .manual)
    let stats = try f.store.writer.read { try LedgerStore.fetchStats($0, ledgerId: f.ledger.id) }
    #expect(stats.rates == ["JPY": Decimal(string: "0.048")!, "CNY": 1])
}

@Test func ledgerCategoriesAreOrderedByUseAndSkipBlankOrDeleted() throws {
    let f = try Fixture()
    try f.expense("拉面", 1000, category: "餐饮", payer: f.me, consumers: [f.me])
    try f.expense("寿司", 1000, category: "餐饮", payer: f.me, consumers: [f.me])
    try f.expense("电车", 1000, category: "交通", payer: f.me, consumers: [f.me])
    try f.expense("空白", 1000, category: " ", payer: f.me, consumers: [f.me])
    try f.expense("无", 1000, payer: f.me, consumers: [f.me])
    let gone = try f.expense("手信", 1000, category: "礼物", payer: f.me, consumers: [f.me])
    try f.store.deleteExpense(id: gone.id)
    let categories = try f.store.writer.read { try LedgerStore.fetchCategories($0, ledgerId: f.ledger.id) }
    #expect(categories == ["餐饮", "交通"])
}

@Test func statsCanBeLimitedToADayAndConvertToSettlementCurrency() throws {
    let f = try Fixture()
    try f.store.setRates(ledgerId: f.ledger.id, ["JPY": Decimal(string: "0.05")!], source: .manual)
    let day = Date(timeIntervalSince1970: 1_790_000_000)
    try f.expense("早饭", 1000, payer: f.me, consumers: [f.me], at: day)
    try f.expense("晚饭", 3000, payer: f.me, consumers: [f.me, f.lin], at: day.addingTimeInterval(3600))
    try f.expense("昨天", 9000, payer: f.me, consumers: [f.me], at: day.addingTimeInterval(-86_400))
    let stats = try f.store.writer.read {
        try LedgerStore.fetchStats($0, ledgerId: f.ledger.id, in: day..<day.addingTimeInterval(7200))
    }
    #expect(stats.categories.reduce(0) { $0 + $1.total.minor } == 20000)
}

@Test func monthStatsCountOnlyThatMonthAndStillListMissingRates() throws {
    let f = try Fixture()
    try f.store.setRates(ledgerId: f.ledger.id, ["JPY": Decimal(string: "0.05")!], source: .manual)
    let zone = TimeZone(identifier: "Asia/Tokyo")!
    let october = LedgerMonth(year: 2026, month: 10)
    try f.expense("十月", 2000, payer: f.me, consumers: [f.me], at: october.range(in: zone).lowerBound)
    try f.expense("十月美元", 500, currency: "USD", payer: f.me, consumers: [f.me], at: october.range(in: zone).lowerBound.addingTimeInterval(3600))
    try f.expense("九月", 9000, payer: f.me, consumers: [f.me], at: october.range(in: zone).lowerBound.addingTimeInterval(-1))
    let stats = try f.store.writer.read { try LedgerStore.fetchStats($0, ledgerId: f.ledger.id, in: october.range(in: zone)) }
    #expect(stats.categories.reduce(0) { $0 + $1.total.minor } == 10_000)
    #expect(stats.missingRates == ["USD"])
    let september = try f.store.writer.read { try LedgerStore.fetchStats($0, ledgerId: f.ledger.id, in: october.adding(-1).range(in: zone)) }
    #expect(september.categories.reduce(0) { $0 + $1.total.minor } == 45_000)
    #expect(september.missingRates.isEmpty)
}
