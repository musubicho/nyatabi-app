import Foundation
import LedgerDomain
import LedgerPersistence
import Testing

private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
private let shanghai = TimeZone(identifier: "Asia/Shanghai")!
private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

@Test func addingMonthsCrossesYears() {
    #expect(LedgerMonth(year: 2026, month: 12).adding(1) == LedgerMonth(year: 2027, month: 1))
    #expect(LedgerMonth(year: 2026, month: 1).adding(-1) == LedgerMonth(year: 2025, month: 12))
    #expect(LedgerMonth(year: 2026, month: 10).adding(-22) == LedgerMonth(year: 2024, month: 12))
}

@Test func monthRangeFollowsTheZone() {
    let october = LedgerMonth(year: 2026, month: 10)
    #expect(october.range(in: tokyo) == at("2026-09-30T15:00:00Z")..<at("2026-10-31T15:00:00Z"))
    #expect(october.range(in: shanghai) == at("2026-09-30T16:00:00Z")..<at("2026-10-31T16:00:00Z"))
    #expect(LedgerMonth(at("2026-09-30T15:30:00Z"), in: tokyo) == october)
    #expect(LedgerMonth(at("2026-09-30T15:30:00Z"), in: shanghai) == LedgerMonth(year: 2026, month: 9))
}

@Test func elapsedDaysCountsToTodayOrTheWholeMonth() {
    let now = at("2026-10-14T03:00:00Z")
    #expect(LedgerMonth(year: 2026, month: 10).elapsedDays(now: now, in: tokyo) == 14)
    #expect(LedgerMonth(year: 2026, month: 9).elapsedDays(now: now, in: tokyo) == 30)
    #expect(LedgerMonth(year: 2026, month: 2).elapsedDays(now: now, in: tokyo) == 28)
    #expect(LedgerMonth(year: 2026, month: 11).elapsedDays(now: now, in: tokyo) == 0)
}

@Test func spanRunsFromTheFirstExpenseToTheLaterOfNowAndTheLastOne() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "日常", type: "notebook", currency: "CNY", myName: "innei")
    let now = at("2026-10-14T03:00:00Z")
    func rows() throws -> [LedgerRow] { try store.writer.read { try LedgerStore.fetchLedgerRows($0, ledgerId: ledger.id) } }
    #expect(try LedgerMonth.span(rows(), now: now, in: tokyo) == LedgerMonth(year: 2026, month: 10)...LedgerMonth(year: 2026, month: 10))
    for date in ["2026-07-20T03:00:00Z", "2026-12-24T03:00:00Z"] {
        try store.createExpense(ExpenseDraft(ledgerId: ledger.id, merchant: "x", occurredAt: at(date), timeZone: "Asia/Tokyo", currency: "CNY",
                                             lines: [LineDraft(name: "x", amountMinor: 100, consumers: [ConsumerDraft(me.id)])],
                                             payments: [PaymentDraft(me.id, amountMinor: 100)]))
    }
    #expect(try LedgerMonth.span(rows(), now: now, in: tokyo) == LedgerMonth(year: 2026, month: 7)...LedgerMonth(year: 2026, month: 12))
}
