import LedgerDomain
import LedgerPersistence
import UIKit

extension LedgerViewController {
    var pastCutoff: String? {
        guard let journey, case .inProgress = TripStage(ledger: ledger, now: Date()) else { return nil }
        return LocalClock.string(Date(), in: TimeZone(identifier: journey.timeZone) ?? .current)
    }

    var pastDaysSummary: (title: String, detail: String)? {
        guard let cutoff = pastCutoff, let journey else { return nil }
        let past = journey.days.filter { $0.date < cutoff }
        guard let first = past.first, let last = past.last else { return nil }
        let tripDays = past.compactMap(\.tripDay)
        let title = switch (tripDays.first, tripDays.last) {
        case let (from?, to?) where from == to: String(localized: "Day \(from) · Past")
        case let (from?, to?): String(localized: "Days \(from)–\(to) · Past")
        default: String(localized: "Earlier days")
        }
        let items = past.flatMap(\.items)
        let expenses = items.flatMap { item -> [EntityID] in
            switch item {
            case .expense(let id): [id]
            case .plan(_, let linked): linked
            default: []
            }
        }.compactMap { rows[$0] }.filter { $0.kind == .expense }
        let planCount = items.count { if case .plan = $0 { true } else { false } }
        let total = ExpenseFilter.summary(expenses, rates: rates, target: ledger.settlementCurrency).total
        let detail = [
            DayFormat.range(first.date, last.date),
            String(localized: "\(expenses.count) expenses"),
            expenses.isEmpty ? nil : total.formatted,
            planCount > 0 ? String(localized: "\(planCount) plans") : nil,
        ].compactMap { $0 }.joined(separator: " · ")
        return (title, detail)
    }

    func revealPastDay(_ date: String) -> Bool {
        guard !showsPastDays, let cutoff = pastCutoff, date < cutoff else { return false }
        showsPastDays = true
        return true
    }
}

extension Journey.Segment {
    var firstDate: String? {
        switch self {
        case .day(let day): day.date
        case .blank(let days): days.first?.date
        }
    }
}
