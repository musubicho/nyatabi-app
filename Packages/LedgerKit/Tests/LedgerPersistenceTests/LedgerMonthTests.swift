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

@Test func completedLedgerOpensAtLastRecordAndStopsThere() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "Finished", type: "notebook", currency: "CNY", myName: "Me")
    for date in ["2026-07-20T03:00:00Z", "2026-08-31T15:30:00Z"] {
        try store.createExpense(ExpenseDraft(ledgerId: ledger.id, merchant: "Meal", occurredAt: at(date), timeZone: "Asia/Tokyo", currency: "CNY",
                                             lines: [LineDraft(name: "Meal", amountMinor: 100, consumers: [ConsumerDraft(me.id)])],
                                             payments: [PaymentDraft(me.id, amountMinor: 100)]))
    }
    let rows = try store.writer.read { try LedgerStore.fetchLedgerRows($0, ledgerId: ledger.id) }
    let archivedAt = at("2026-09-15T03:00:00Z")
    let now = at("2027-01-14T03:00:00Z")
    #expect(LedgerMonth.initial(rows, archivedAt: archivedAt, now: now, in: tokyo) == LedgerMonth(year: 2026, month: 9))
    #expect(LedgerMonth.span(rows, archivedAt: archivedAt, now: now, in: tokyo) == LedgerMonth(year: 2026, month: 7)...LedgerMonth(year: 2026, month: 9))
    #expect(LedgerMonth.initial(rows, archivedAt: archivedAt, now: now, in: shanghai) == LedgerMonth(year: 2026, month: 8))
    #expect(LedgerMonth.span(rows, archivedAt: archivedAt, now: now, in: shanghai).upperBound == LedgerMonth(year: 2026, month: 8))

    // Being settled does not finish a ledger; reopening restores the current month.
    #expect(LedgerMonth.initial(rows, archivedAt: nil, now: now, in: tokyo) == LedgerMonth(year: 2027, month: 1))
    #expect(LedgerMonth.span(rows, now: now, in: tokyo).upperBound == LedgerMonth(year: 2027, month: 1))
}

@Test func emptyCompletedLedgerUsesCompletionMonthInItsTimeZone() {
    let archivedAt = at("2026-08-31T15:30:00Z")
    let now = at("2027-01-14T03:00:00Z")
    for (zone, expected) in [(tokyo, LedgerMonth(year: 2026, month: 9)), (shanghai, LedgerMonth(year: 2026, month: 8))] {
        #expect(LedgerMonth.initial([], archivedAt: archivedAt, now: now, in: zone) == expected)
        #expect(LedgerMonth.span([], archivedAt: archivedAt, now: now, in: zone) == expected...expected)
    }
    #expect(LedgerMonth.initial([], archivedAt: nil, now: now, in: tokyo) == LedgerMonth(year: 2027, month: 1))
}

@Test func anEmptyMonthPointsBackToTheLatestEarlierMonthWithAnExpense() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, me) = try store.createLedger(name: "日常", type: "notebook", currency: "CNY", myName: "innei")
    func rows() throws -> [LedgerRow] { try store.writer.read { try LedgerStore.fetchLedgerRows($0, ledgerId: ledger.id) } }
    let december = LedgerMonth(year: 2026, month: 12)
    #expect(try LedgerMonth.nearestSpent(rows(), from: december, in: tokyo) == nil)
    for date in ["2026-07-20T03:00:00Z", "2026-09-26T03:00:00Z", "2027-02-01T03:00:00Z"] {
        try store.createExpense(ExpenseDraft(ledgerId: ledger.id, merchant: "x", occurredAt: at(date), timeZone: "Asia/Tokyo", currency: "CNY",
                                             lines: [LineDraft(name: "x", amountMinor: 100, consumers: [ConsumerDraft(me.id)])],
                                             payments: [PaymentDraft(me.id, amountMinor: 100)]))
    }
    #expect(try LedgerMonth.nearestSpent(rows(), from: december, in: tokyo) == LedgerMonth(year: 2026, month: 9))
    #expect(try LedgerMonth.nearestSpent(rows(), from: LedgerMonth(year: 2026, month: 5), in: tokyo) == LedgerMonth(year: 2026, month: 7))
}
