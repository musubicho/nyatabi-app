import Foundation
import LedgerDomain

public struct LedgerMonth: Hashable, Comparable, Sendable {
    public var year: Int
    public var month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public init(_ date: Date, in zone: TimeZone) {
        let parts = Self.calendar(zone).dateComponents([.year, .month], from: date)
        self.init(year: parts.year ?? 1970, month: parts.month ?? 1)
    }

    public func range(in zone: TimeZone) -> Range<Date> {
        let calendar = Self.calendar(zone)
        let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? .distantPast
        return start..<(calendar.date(byAdding: .month, value: 1, to: start) ?? start)
    }

    public func adding(_ months: Int) -> LedgerMonth {
        let index = year * 12 + (month - 1) + months
        return LedgerMonth(year: index / 12, month: index % 12 + 1)
    }

    public func elapsedDays(now: Date, in zone: TimeZone) -> Int {
        let current = LedgerMonth(now, in: zone)
        let calendar = Self.calendar(zone)
        if self > current { return 0 }
        if self < current { return calendar.range(of: .day, in: .month, for: range(in: zone).lowerBound)?.count ?? 0 }
        return calendar.component(.day, from: now)
    }

    public static func initial(_ rows: [LedgerRow], archivedAt: Date?, now: Date, in zone: TimeZone) -> LedgerMonth {
        guard let archivedAt else { return LedgerMonth(now, in: zone) }
        return LedgerMonth(rows.map(\.occurredAt).max() ?? archivedAt, in: zone)
    }

    public static func nearestSpent(_ rows: [LedgerRow], from month: LedgerMonth, in zone: TimeZone) -> LedgerMonth? {
        let months = Set(rows.filter { $0.kind == .expense }.map { LedgerMonth($0.occurredAt, in: zone) }).subtracting([month])
        return months.filter { $0 < month }.max() ?? months.filter { $0 > month }.min()
    }

    public static func span(_ rows: [LedgerRow], archivedAt: Date? = nil, now: Date, in zone: TimeZone) -> ClosedRange<LedgerMonth> {
        let current = LedgerMonth(now, in: zone)
        let months = rows.map { LedgerMonth($0.occurredAt, in: zone) }
        if let archivedAt {
            let fallback = LedgerMonth(archivedAt, in: zone)
            return (months.min() ?? fallback)...(months.max() ?? fallback)
        }
        return min(months.min() ?? current, current)...max(months.max() ?? current, current)
    }

    public static func < (lhs: LedgerMonth, rhs: LedgerMonth) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }
}
