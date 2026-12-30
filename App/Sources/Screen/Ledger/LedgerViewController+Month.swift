import LedgerDomain
import LedgerPersistence
import SwiftUI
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
            self?.statPeople = stats.people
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
        ledger.isTrip ? nil : dailyHero(for: selectedMonth, total: total, selectedDay: selectedDay)
    }

    private func adjacentHero(_ delta: Int) -> DailyHero {
        let month = selectedMonth.adding(delta)
        return dailyHero(for: month, total: Money(minor: dayMinors(month).reduce(0, +), currency: total.currency), selectedDay: nil)
    }

    private func dailyHero(for month: LedgerMonth, total: Money, selectedDay: Int?) -> DailyHero {
        let now = Date()
        let calendar = monthCalendar
        let span = LedgerMonth.span(allRows, archivedAt: ledger.archivedAt, now: now, in: monthZone)
        let range = month.range(in: monthZone)
        let start = range.lowerBound
        let elapsed = month.elapsedDays(now: now, in: monthZone)
        let isCurrent = month == LedgerMonth(now, in: monthZone)
        let spent = dayMinors(month)
        var dayStyle = Date.FormatStyle.dateTime.month(.abbreviated).day().weekday(.abbreviated)
        dayStyle.timeZone = monthZone
        let bars = spent.indices.map { index -> DailyHero.Bar in
            let day = index + 1
            let date = calendar.date(byAdding: .day, value: index, to: start) ?? start
            return DailyHero.Bar(day: day, minor: spent[index], startsWeek: day > 1 && calendar.component(.weekday, from: date) == calendar.firstWeekday,
                                 isWeekend: calendar.isDateInWeekend(date), isFuture: day > elapsed, isToday: isCurrent && day == elapsed,
                                 name: date.formatted(dayStyle))
        }
        let selected = selectedDay ?? (isCurrent ? elapsed : bars.last { $0.minor > 0 }?.day)
        let count = allRows.count { $0.kind == .expense && range.contains($0.occurredAt) }
        let average = elapsed > 0 ? (total.decimal / Decimal(elapsed)).formatted(.currency(code: total.currency).precision(.fractionLength(0))) : nil
        let previous = month.adding(-1)
        let next = month.adding(1)
        let expenses = allRows.filter { $0.kind == .expense }
        let calendarYear = month.year == LedgerMonth(now, in: monthZone).year
        let yearRows = expenses.filter { calendar.component(.year, from: $0.occurredAt) == month.year }
        return DailyHero(
            title: label(month, .dateTime.month(.abbreviated)),
            year: label(month, .dateTime.year()),
            totalTitle: isCurrent ? String(localized: "Spent this month") : String(localized: "Spent in \(label(month, .dateTime.month(.abbreviated)))"),
            total: total,
            rangeTitle: calendarYear ? String(localized: "This year") : label(month, .dateTime.year()),
            rangeTotal: ExpenseFilter.summary(yearRows, rates: rates, target: total.currency).total,
            allTotal: ExpenseFilter.summary(expenses, rates: rates, target: total.currency).total,
            count: count, average: average, bars: bars,
            previous: month > span.lowerBound ? DailyHero.Peek(label: label(previous, .dateTime.month(.abbreviated)), minors: Array(dayMinors(previous).suffix(4))) : nil,
            next: month < span.upperBound ? DailyHero.Peek(label: label(next, .dateTime.month(.abbreviated)), minors: Array(dayMinors(next).prefix(4))) : nil,
            selected: selected.flatMap { day in bars.first { $0.day == day } },
            selectedTotal: Money(minor: selected.map { spent[$0 - 1] } ?? 0, currency: total.currency)
        )
    }

    func pickMonth() {
        let span = LedgerMonth.span(allRows, archivedAt: ledger.archivedAt, now: Date(), in: monthZone)
        let currency = total.currency
        let minors = Dictionary(grouping: allRows.filter { $0.kind == .expense }) { LedgerMonth($0.occurredAt, in: monthZone) }
            .mapValues { ExpenseFilter.summary($0, rates: rates, target: currency).total.minor }
        let years = (span.lowerBound.year...span.upperBound.year).map { year in
            let months = (1...12).map { number in
                let month = LedgerMonth(year: year, month: number)
                return MonthPickerYear.Month(month: month, label: label(month, .dateTime.month(.abbreviated)), name: label(month, .dateTime.month(.wide).year()),
                                             minor: minors[month] ?? 0, isEnabled: span.contains(month))
            }
            return MonthPickerYear(year: year, total: Money(minor: months.reduce(0) { $0 + $1.minor }, currency: currency), months: months)
        }
        let picker = MonthPickerView(years: years, currency: currency, selected: selectedMonth, onPick: { [weak self] month in
            guard let self else { return }
            dismiss(animated: true)
            let delta = (month.year - selectedMonth.year) * 12 + month.month - selectedMonth.month
            if delta != 0 { moveMonth(by: delta) }
        }, onClose: { [weak self] in self?.dismiss(animated: true) })
        let host = UIHostingController(rootView: picker)
        host.sheetPresentationController?.detents = [.medium(), .large()]
        present(host, animated: true)
    }

    func moveMonth(by delta: Int) {
        didSelectInitialMonth = true
        selectedMonth = selectedMonth.adding(delta)
        selectedDay = nil
        observeStats()
        applyFilter(animated: false)
        slideListIn(from: delta)
    }

    private func slideListIn(from delta: Int) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        collectionView.layoutIfNeeded()
        let offset = CGFloat(delta.signum()) * collectionView.bounds.width * 0.25
        let cells = collectionView.indexPathsForVisibleItems
            .filter { dataSource.sectionIdentifier(for: $0.section) != .summary }
            .compactMap(collectionView.cellForItem)
        let views: [UIView] = cells + collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader)
        for view in views {
            view.transform = CGAffineTransform(translationX: offset, y: 0)
            view.alpha = 0
        }
        UIView.animate(springDuration: 0.3, bounce: 0) {
            for view in views {
                view.transform = .identity
                view.alpha = 1
            }
        }
    }

    func addMonthSwipe() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(swipeMonth(_:)))
        pan.delegate = self
        collectionView.addGestureRecognizer(pan)
    }

    @objc private func swipeMonth(_ pan: UIPanGestureRecognizer) {
        let swipe = monthSwipe
        let dx = pan.translation(in: collectionView).x
        let allowed = (dx > 0 ? swipe.previous : swipe.next) != nil
        let projected = dx + pan.velocity(in: collectionView).x * 0.15
        switch pan.state {
        case .began:
            let hero = dailyHero
            swipe.previous = hero?.previous == nil ? nil : adjacentHero(-1)
            swipe.next = hero?.next == nil ? nil : adjacentHero(1)
        case .changed:
            swipe.offset = allowed ? dx : dx * 0.2
        case .ended where allowed && abs(projected) > swipe.page * 0.25 && projected.sign == dx.sign:
            withAnimation(.spring(duration: 0.3, bounce: 0)) {
                swipe.offset = dx > 0 ? swipe.page : -swipe.page
            } completion: { [weak self] in
                self?.moveMonth(by: dx > 0 ? -1 : 1)
                swipe.reset()
            }
        default:
            withAnimation(.spring(duration: 0.3, bounce: 0.2)) {
                swipe.offset = 0
            } completion: {
                swipe.reset()
            }
        }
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

    func openYearStats() {
        guard let year = monthCalendar.dateInterval(of: .year, for: selectedMonth.range(in: monthZone).lowerBound) else { return }
        let title = String(localized: "Stats · \(label(selectedMonth, .dateTime.year()))")
        navigationController?.pushViewController(LedgerStatsViewController(ledgerId: ledger.id, range: year.start..<year.end, title: title), animated: true)
    }

    func openAllStats() {
        let title = String(localized: "Stats · \(String(localized: "All time"))")
        navigationController?.pushViewController(LedgerStatsViewController(ledgerId: ledger.id, range: nil, title: title), animated: true)
    }

    var nearestSpentMonth: (month: LedgerMonth, name: String, total: Money)? {
        guard !ledger.isTrip, let month = LedgerMonth.nearestSpent(allRows, from: selectedMonth, in: monthZone) else { return nil }
        let range = month.range(in: monthZone)
        let total = ExpenseFilter.summary(allRows.filter { range.contains($0.occurredAt) }, rates: rates, target: total.currency).total
        var style = Date.FormatStyle.dateTime.month(.abbreviated)
        if month.year != selectedMonth.year { style = style.year() }
        return (month, label(month, style), total)
    }

    func showMonth(_ month: LedgerMonth) {
        let delta = (month.year - selectedMonth.year) * 12 + month.month - selectedMonth.month
        if delta != 0 { moveMonth(by: delta) }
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
}

extension LedgerViewController: UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let pan = gesture as? UIPanGestureRecognizer, !ledger.isTrip,
              let indexPath = dataSource.indexPath(for: .balance),
              let hero = collectionView.cellForItem(at: indexPath) else { return false }
        let velocity = pan.velocity(in: collectionView)
        return abs(velocity.x) > abs(velocity.y) * 1.5 && hero.frame.contains(pan.location(in: collectionView))
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other === collectionView.panGestureRecognizer
    }

    // SwiftUI buttons in the hero keep their tap after a UIKit pan wins; make them wait for the swipe to fail.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard let view = other.view, let indexPath = dataSource.indexPath(for: .balance),
              let hero = collectionView.cellForItem(at: indexPath) else { return false }
        return view.isDescendant(of: hero)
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
