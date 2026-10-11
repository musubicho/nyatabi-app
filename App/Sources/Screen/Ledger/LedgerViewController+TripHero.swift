import LedgerDomain
import LedgerPersistence
import UIKit

extension LedgerViewController {
    var tripHero: TripHero? {
        guard ledger.isTrip, let start = ledger.startsOn, let end = ledger.endsOn, let stage = TripStage(ledger: ledger, now: Date()) else { return nil }
        let zone = HomePicker.zone(of: ledger)
        let now = Date()
        let today = LocalClock.string(now, in: zone)
        let currency = ledger.settlementCurrency
        let expenses = allRows.filter { $0.kind == .expense }
        let day = { (row: LedgerRow) in LocalClock.string(row.occurredAt, in: zone) }
        let sum = { (rows: [LedgerRow]) in ExpenseFilter.summary(rows, rates: self.rates, target: currency).total }
        let focusRows: [LedgerRow]
        let detail: String?
        switch stage {
        case .inProgress(let index, _):
            focusRows = expenses.filter { day($0) == today }
            let earlier = sum(expenses.filter { let date = day($0); return date >= start && date < today })
            detail = index > 1 && earlier.minor > 0
                ? String(localized: "Earlier days averaged \(Money(minor: earlier.minor / Int64(index - 1), currency: currency).formatted)")
                : nil
        case .upcoming, .finished:
            focusRows = expenses
            let days = Int64((LocalClock.days(from: start, to: end) ?? 0) + 1)
            let people = Int64(max(1, participants.count { !$0.isGuest }))
            let spent = sum(focusRows)
            detail = [
                people > 1 ? String(localized: "\(Money(minor: spent.minor / people, currency: currency).formatted) per person") : nil,
                String(localized: "\(Money(minor: spent.minor / days, currency: currency).formatted) daily average"),
            ].compactMap { $0 }.joined(separator: " · ")
        }
        let shares = { (rows: [LedgerRow]) in
            HomeRow.shares(Dictionary(grouping: rows) { row in row.category.flatMap { $0.isEmpty ? nil : $0 } ?? CategoryPresets.other }.map { ($0.key, sum($0.value)) })
        }
        return TripHero(
            focus: sum(focusRows),
            count: focusRows.count,
            detail: detail,
            shares: shares(focusRows),
            tripShares: shares(expenses),
            next: TripProgress.nextPlan(Array(plans.values), now: now, timeZone: zone),
            later: plans.values
                .filter { $0.canceledAt == nil && $0.deletedAt == nil && ($0.startDate ?? "") > today }
                .min { ($0.startDate ?? "", $0.startTime ?? "~") < ($1.startDate ?? "", $1.startTime ?? "~") }
                .map { plan in
                    let date = plan.startDate ?? ""
                    return (plan, LocalClock.days(from: today, to: date) == 1 ? String(localized: "Tomorrow") : DayFormat.monthDay(date) ?? date)
                },
            prepaid: sum(expenses.filter { day($0) < start })
        )
    }

    func openHeroPlan(_ plan: Plan) {
        _ = selectJourneyItem(.plan(plan.id))
    }
}
