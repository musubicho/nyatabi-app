import LedgerDomain
import Testing

private func cny(_ minor: Int64) -> Money { Money(minor: minor, currency: "CNY") }

@Test func aTripShowsTheWholeTrip() {
    #expect(SpendFigure.headline(isTrip: true, total: cny(2_878_518), month: cny(0), year: cny(0)) == SpendFigure(period: .trip, amount: cny(2_878_518)))
}

@Test func anEverydayLedgerShowsThisMonthFirst() {
    #expect(SpendFigure.headline(isTrip: false, total: cny(90_000), month: cny(3_500), year: cny(40_000)) == SpendFigure(period: .month, amount: cny(3_500)))
}

@Test func anEmptyMonthFallsBackToTheYearThenAllTime() {
    #expect(SpendFigure.headline(isTrip: false, total: cny(90_000), month: cny(0), year: cny(34_500)) == SpendFigure(period: .year, amount: cny(34_500)))
    #expect(SpendFigure.headline(isTrip: false, total: cny(90_000), month: cny(0), year: cny(0)) == SpendFigure(period: .all, amount: cny(90_000)))
}

@Test func nothingSpentHasNoFigure() {
    #expect(SpendFigure.headline(isTrip: true, total: cny(0), month: cny(0), year: cny(0)) == nil)
    #expect(SpendFigure.headline(isTrip: false, total: cny(0), month: cny(0), year: cny(0)) == nil)
}
