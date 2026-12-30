import Foundation

// Outside its own page a ledger shows one spending figure: a trip the whole trip; an everyday ledger this month,
// falling back to this year and then all time so an empty month never reads as nothing spent.
public struct SpendFigure: Hashable, Sendable {
    public enum Period: Hashable, Sendable { case trip, month, year, all }

    public var period: Period
    public var amount: Money

    public init(period: Period, amount: Money) {
        self.period = period
        self.amount = amount
    }

    public static func headline(isTrip: Bool, total: Money, month: Money, year: Money) -> SpendFigure? {
        if isTrip { return total.minor > 0 ? SpendFigure(period: .trip, amount: total) : nil }
        if month.minor > 0 { return SpendFigure(period: .month, amount: month) }
        if year.minor > 0 { return SpendFigure(period: .year, amount: year) }
        return total.minor > 0 ? SpendFigure(period: .all, amount: total) : nil
    }
}
