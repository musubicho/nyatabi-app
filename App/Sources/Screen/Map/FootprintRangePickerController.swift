import LedgerDomain
import UIKit

final class FootprintRangePickerController: UIViewController, UICalendarSelectionMultiDateDelegate, UICalendarViewDelegate {
    var onPick: (FootprintRange) -> Void = { _ in }
    private let trips: [FootprintTrip]
    private let recordedDays: Set<String>
    private let tripDays: Set<String>
    private let firstDay: Date
    private let calendar = Calendar.current
    private let calendarView = UICalendarView()
    private lazy var selection = UICalendarSelectionMultiDate(delegate: self)
    private let summary = UILabel()
    private let tripStack = UIStackView()
    private var anchor: DateComponents?
    private var picked: DateInterval?
    private var pickedTrip: FootprintTrip?

    init(range: FootprintRange, trips: [FootprintTrip], recordedDays: Set<String>, firstDay: Date) {
        self.trips = trips
        self.recordedDays = recordedDays
        self.firstDay = firstDay
        let calendar = Calendar.current
        tripDays = Set(trips.flatMap { trip in
            stride(from: calendar.startOfDay(for: trip.interval.start), to: trip.interval.end, by: 86_400).map { LocalClock.string($0, in: calendar.timeZone) }
        })
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Time Range")
        switch range {
        case .trip(let trip):
            pickedTrip = trip
            picked = trip.interval
        case .custom(let interval): picked = interval
        default: break
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.finish() })
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "footprint-range-done"
        calendarView.calendar = calendar
        calendarView.delegate = self
        calendarView.selectionBehavior = selection
        calendarView.tintColor = .accent
        calendarView.availableDateRange = DateInterval(start: calendar.startOfDay(for: min(firstDay, .now)), end: .now)
        calendarView.backgroundColor = .cardBackground
        calendarView.layer.cornerRadius = Spacing.radius
        calendarView.layer.cornerCurve = .continuous
        calendarView.accessibilityIdentifier = "footprint-range-calendar"
        summary.font = .appPreferredFont(forTextStyle: .subheadline)
        summary.textColor = .secondaryLabel
        summary.numberOfLines = 0
        summary.accessibilityIdentifier = "footprint-range-summary"
        let content = UIStackView(arrangedSubviews: [tripSection, calendarView, summary])
        content.axis = .vertical
        content.spacing = Spacing.l
        content.setCustomSpacing(Spacing.m, after: calendarView)
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        scroll.addSubview(content)
        view.addSubview(scroll)
        for child in [scroll, content] as [UIView] { child.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Spacing.m),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Spacing.xl),
            content.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: Spacing.l),
            content.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -Spacing.l),
        ])
        if let picked { select(picked) }
        refresh()
    }

    private var tripSection: UIView {
        let label = UILabel()
        label.text = String(localized: "Trips")
        label.font = .appPreferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        tripStack.axis = .horizontal
        tripStack.spacing = Spacing.s
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.clipsToBounds = false
        scroll.addSubview(tripStack)
        tripStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tripStack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor), tripStack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            tripStack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor), tripStack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            scroll.heightAnchor.constraint(equalTo: tripStack.heightAnchor),
        ])
        let section = UIStackView(arrangedSubviews: [label, scroll])
        section.axis = .vertical
        section.spacing = Spacing.s
        section.isHidden = trips.isEmpty
        return section
    }

    private func refresh() {
        tripStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for trip in trips.prefix(12) {
            let button = UIButton.capsule(trip == pickedTrip ? .tint : .neutral, small: false)
            button.configuration?.title = trip.name
            button.configuration?.subtitle = FootprintRange.days(trip.interval)
            button.configuration?.titleAlignment = .leading
            button.accessibilityIdentifier = "footprint-range-pick-trip-\(trip.id)"
            button.addAction(UIAction { [weak self] _ in self?.pick(trip) }, for: .primaryActionTriggered)
            tripStack.addArrangedSubview(button)
        }
        navigationItem.rightBarButtonItem?.isEnabled = picked != nil
        guard let picked else {
            summary.text = String(localized: "Tap a day, then another day to pick a span.")
            return
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: picked.start), to: picked.end.addingTimeInterval(-1)).day.map { $0 + 1 } ?? 1
        summary.text = "\(FootprintRange.days(picked)) · " + String(localized: "\(days) days")
    }

    private func pick(_ trip: FootprintTrip) {
        anchor = nil
        pickedTrip = trip
        picked = trip.interval
        select(trip.interval)
        calendarView.setVisibleDateComponents(calendar.dateComponents([.year, .month, .day], from: trip.interval.start), animated: true)
        refresh()
    }

    private func select(_ interval: DateInterval) {
        let start = calendar.startOfDay(for: interval.start)
        selection.selectedDates = stride(from: start, to: interval.end, by: 86_400).map { calendar.dateComponents([.year, .month, .day], from: $0) }
    }

    private func dayInterval(_ components: DateComponents) -> DateInterval? {
        guard let start = calendar.date(from: components).map(calendar.startOfDay), let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        return DateInterval(start: start, end: end)
    }

    private func tap(_ components: DateComponents) {
        pickedTrip = nil
        guard let day = dayInterval(components) else { return }
        if let anchor, let first = dayInterval(anchor) {
            let span = DateInterval(start: min(first.start, day.start), end: max(first.end, day.end))
            self.anchor = nil
            picked = span
            select(span)
        } else {
            anchor = components
            picked = day
            select(day)
        }
        refresh()
    }

    private func finish() {
        if let pickedTrip { onPick(.trip(pickedTrip)) } else if let picked { onPick(.custom(picked)) }
        dismiss(animated: true)
    }

    func multiDateSelection(_ selection: UICalendarSelectionMultiDate, didSelectDate dateComponents: DateComponents) { tap(dateComponents) }

    func multiDateSelection(_ selection: UICalendarSelectionMultiDate, didDeselectDate dateComponents: DateComponents) { tap(dateComponents) }

    func calendarView(_ calendarView: UICalendarView, decorationFor dateComponents: DateComponents) -> UICalendarView.Decoration? {
        guard let year = dateComponents.year, let month = dateComponents.month, let day = dateComponents.day else { return nil }
        let key = String(format: "%04d-%02d-%02d", year, month, day)
        if tripDays.contains(key) { return .default(color: .kin, size: .small) }
        return recordedDays.contains(key) ? .default(color: .accent, size: .small) : nil
    }
}
