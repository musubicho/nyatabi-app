import LedgerDomain
import LedgerPersistence
import UIKit

extension LedgerViewController {
    private var monthZone: TimeZone { HomePicker.zone(of: ledger) }

    private var monthRange: Range<Date>? { ledger.isTrip ? nil : selectedMonth.range(in: monthZone) }

    private var monthCalendar: Calendar {
        var calendar = Calendar.current
        calendar.timeZone = monthZone
        return calendar
    }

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

    var dailyHero: DailyHero? {
        guard !ledger.isTrip else { return nil }
        let now = Date()
        let calendar = monthCalendar
        let span = LedgerMonth.span(allRows, archivedAt: ledger.archivedAt, now: now, in: monthZone)
        let start = selectedMonth.range(in: monthZone).lowerBound
        let elapsed = selectedMonth.elapsedDays(now: now, in: monthZone)
        let isCurrent = selectedMonth == LedgerMonth(now, in: monthZone)
        let spent = dayMinors(selectedMonth)
        var dayStyle = Date.FormatStyle.dateTime.month(.abbreviated).day().weekday(.abbreviated)
        dayStyle.timeZone = monthZone
        let bars = spent.indices.map { index -> DailyHero.Bar in
            let day = index + 1
            let date = calendar.date(byAdding: .day, value: index, to: start)!
            return DailyHero.Bar(day: day, minor: spent[index], startsWeek: day > 1 && calendar.component(.weekday, from: date) == calendar.firstWeekday,
                                 isWeekend: calendar.isDateInWeekend(date), isFuture: day > elapsed, isToday: isCurrent && day == elapsed,
                                 name: date.formatted(dayStyle))
        }
        let selected = selectedDay ?? (isCurrent ? elapsed : bars.last { $0.minor > 0 }?.day)
        let count = rowsInSelectedMonth(allRows).count { $0.kind == .expense }
        let average = elapsed > 0 ? (total.decimal / Decimal(elapsed)).formatted(.currency(code: total.currency).precision(.fractionLength(0))) : nil
        let previous = selectedMonth.adding(-1)
        let next = selectedMonth.adding(1)
        return DailyHero(
            title: label(selectedMonth, .dateTime.month(.abbreviated)),
            year: label(selectedMonth, .dateTime.year()),
            total: total, count: count, average: average, bars: bars,
            previous: selectedMonth > span.lowerBound ? DailyHero.Peek(label: label(previous, .dateTime.month(.abbreviated)), minors: Array(dayMinors(previous).suffix(4))) : nil,
            next: selectedMonth < span.upperBound ? DailyHero.Peek(label: label(next, .dateTime.month(.abbreviated)), minors: Array(dayMinors(next).prefix(4))) : nil,
            selected: selected.flatMap { day in bars.first { $0.day == day } },
            selectedTotal: Money(minor: selected.map { spent[$0 - 1] } ?? 0, currency: total.currency)
        )
    }

    func moveMonth(by delta: Int) {
        didSelectInitialMonth = true
        selectedMonth = selectedMonth.adding(delta)
        selectedDay = nil
        observeStats()
        applyFilter(animated: false)
    }

    func selectDay(_ day: Int) {
        selectedDay = day
        reloadBalance()
        let target = DateComponents(year: selectedMonth.year, month: selectedMonth.month, day: day)
        guard let section = dataSource.snapshot().sectionIdentifiers.firstIndex(where: {
            guard case .day(let components) = $0 else { return false }
            return components.year == target.year && components.month == target.month && components.day == target.day
        }) else { return }
        let header = collectionView.layoutAttributesForSupplementaryElement(ofKind: UICollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section))
        guard let top = header?.frame.minY else { return }
        let offset = top - collectionView.adjustedContentInset.top - ExpenseFilterBar.height
        let maxOffset = max(-collectionView.adjustedContentInset.top, collectionView.contentSize.height - collectionView.bounds.height + collectionView.adjustedContentInset.bottom)
        collectionView.setContentOffset(CGPoint(x: 0, y: min(maxOffset, max(-collectionView.adjustedContentInset.top, offset))), animated: true)
    }

    func openStats() {
        let title = ledger.isTrip ? String(localized: "Stats") : String(localized: "Stats · \(monthLabel(now: Date()))")
        navigationController?.pushViewController(LedgerStatsViewController(ledgerId: ledger.id, range: monthRange, title: title), animated: true)
    }

    private func dayMinors(_ month: LedgerMonth) -> [Int64] {
        let calendar = monthCalendar
        let range = month.range(in: monthZone)
        let days = calendar.range(of: .day, in: .month, for: range.lowerBound)?.count ?? 30
        let byDay = Dictionary(grouping: allRows.filter { $0.kind == .expense && range.contains($0.occurredAt) }) { calendar.component(.day, from: $0.occurredAt) }
        return (1...days).map { ExpenseFilter.summary(byDay[$0] ?? [], rates: rates, target: total.currency).total.minor }
    }

    private func label(_ month: LedgerMonth, _ style: Date.FormatStyle) -> String {
        var style = style
        style.timeZone = monthZone
        return month.range(in: monthZone).lowerBound.formatted(style)
    }

    private func monthLabel(now: Date) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated)
        if LedgerMonth(now, in: monthZone).year != selectedMonth.year { style = style.year() }
        return label(selectedMonth, style)
    }
}
