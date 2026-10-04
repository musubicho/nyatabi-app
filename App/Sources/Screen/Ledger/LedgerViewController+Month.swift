import LedgerDomain
import LedgerPersistence
import UIKit

extension LedgerViewController {
    private var monthZone: TimeZone { HomePicker.zone(of: ledger) }

    private var monthRange: Range<Date>? { ledger.isTrip ? nil : selectedMonth.range(in: monthZone) }

    func observeStats() {
        let store = AppServices.store
        statsObservation = store.observeStats(ledgerId: ledger.id, range: monthRange).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] stats in
            self?.total = Money(minor: stats.categories.reduce(0) { $0 + $1.total.minor }, currency: stats.currency)
            self?.missingRates = stats.missingRates
            self?.rates = stats.rates
            self?.reloadBalance()
        }
    }

    func rowsInSelectedMonth(_ rows: [LedgerRow]) -> [LedgerRow] {
        guard let range = monthRange else { return rows }
        return rows.filter { range.contains($0.occurredAt) }
    }

    var monthStat: LedgerMonthStat? {
        guard !ledger.isTrip else { return nil }
        let now = Date()
        let span = LedgerMonth.span(allRows, archivedAt: ledger.archivedAt, now: now, in: monthZone)
        let days = selectedMonth.elapsedDays(now: now, in: monthZone)
        let average = days > 0 ? (total.decimal / Decimal(days)).formatted(.currency(code: total.currency).precision(.fractionLength(0))) : nil
        return LedgerMonthStat(label: monthLabel(now: now), count: rowsInSelectedMonth(allRows).count { $0.kind == .expense }, average: average,
                               canGoBack: selectedMonth > span.lowerBound, canGoForward: selectedMonth < span.upperBound)
    }

    func moveMonth(by delta: Int) {
        didSelectInitialMonth = true
        selectedMonth = selectedMonth.adding(delta)
        observeStats()
        applyFilter(animated: false)
    }

    func openStats() {
        let title = ledger.isTrip ? String(localized: "Stats") : String(localized: "Stats · \(monthLabel(now: Date()))")
        navigationController?.pushViewController(LedgerStatsViewController(ledgerId: ledger.id, range: monthRange, title: title), animated: true)
    }

    private func monthLabel(now: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = monthZone
        guard let date = calendar.date(from: DateComponents(year: selectedMonth.year, month: selectedMonth.month, day: 1)) else { return "" }
        var style = Date.FormatStyle.dateTime.month(.abbreviated)
        if LedgerMonth(now, in: monthZone).year != selectedMonth.year { style = style.year() }
        style.timeZone = monthZone
        return date.formatted(style)
    }
}
