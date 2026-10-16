import LedgerDomain
import UIKit

extension FootprintRange {
    var title: String {
        switch self {
        case .lastDay: String(localized: "Last 24 Hours")
        case .today: String(localized: "Today")
        case .week: String(localized: "7 Days")
        case .month: String(localized: "30 Days")
        case .year: String(localized: "This Year")
        case .all: String(localized: "All Time")
        case .trip(let trip): trip.name
        case .custom(let interval): Self.days(interval)
        }
    }

    var key: String {
        switch self {
        case .lastDay: "24h"
        case .today: "today"
        case .week: "7d"
        case .month: "30d"
        case .year: "year"
        case .all: "all"
        case .trip: "trip"
        case .custom: "custom"
        }
    }

    static func days(_ interval: DateInterval) -> String {
        let last = max(interval.start, interval.end.addingTimeInterval(-1))
        return (interval.start..<last).formatted(Date.IntervalFormatStyle(date: .abbreviated, time: .omitted))
    }
}

extension FootprintBrowserViewController {
    func setUpRangeBar() {
        rangeBar.showsHorizontalScrollIndicator = false
        rangeBar.contentInset = UIEdgeInsets(top: 0, left: 20, bottom: 0, right: 20)
        rangeBar.clipsToBounds = false
        rangeBar.accessibilityIdentifier = "footprint-range-bar"
        rangeStack.axis = .horizontal
        rangeStack.spacing = Spacing.s
        rangeStack.translatesAutoresizingMaskIntoConstraints = false
        rangeBar.addSubview(rangeStack)
        rangeBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rangeBar)
        NSLayoutConstraint.activate([
            rangeBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            rangeBar.leadingAnchor.constraint(equalTo: view.leadingAnchor), rangeBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            rangeBar.heightAnchor.constraint(equalTo: rangeStack.heightAnchor),
            rangeStack.topAnchor.constraint(equalTo: rangeBar.contentLayoutGuide.topAnchor),
            rangeStack.leadingAnchor.constraint(equalTo: rangeBar.contentLayoutGuide.leadingAnchor),
            rangeStack.trailingAnchor.constraint(equalTo: rangeBar.contentLayoutGuide.trailingAnchor),
            rangeStack.bottomAnchor.constraint(equalTo: rangeBar.contentLayoutGuide.bottomAnchor),
            rangeStack.heightAnchor.constraint(equalTo: rangeBar.frameLayoutGuide.heightAnchor),
        ])
    }

    func updateRangeBar() {
        let chips = FootprintRangeChip.chips(trips: trips)
        if chips != renderedChips || range != renderedChipRange {
            renderedChips = chips
            renderedChipRange = range
            rangeStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for chip in chips { rangeStack.addArrangedSubview(chipButton(chip)) }
        }
        panel.rangeItem.menu = rangeMenu
        panel.rangeItem.accessibilityLabel = range.title
    }

    func setRange(_ next: FootprintRange) {
        guard next != range else { return }
        range = next
        expandedStay = nil
        rangeTrack = []
        rangeMeters = nil
        fitsRangeOnLoad = true
        render()
        drawRangeTrack()
        fitMap(animated: true)
        rangeBar.layoutIfNeeded()
        if let selected = rangeStack.arrangedSubviews.first(where: { $0.accessibilityTraits.contains(.selected) }) {
            rangeBar.scrollRectToVisible(rangeStack.convert(selected.frame, to: rangeBar).insetBy(dx: -20, dy: 0), animated: true)
        }
    }

    var rangeMenu: UIMenu {
        let presets = FootprintRange.presets.map { preset in
            UIAction(title: preset.title, state: preset == range ? .on : .off) { [weak self] _ in self?.setRange(preset) }
        }
        let custom = UIAction(title: String(localized: "Custom…"), musubi: "calendar") { [weak self] _ in self?.presentCustomRange() }
        var children: [UIMenuElement] = [UIMenu(options: .displayInline, children: presets)]
        if !trips.isEmpty { children.append(UIMenu(title: String(localized: "Trips"), image: MusubiIcon.menuImage(for: "airplane"), children: tripMenuElements)) }
        children.append(UIMenu(options: .displayInline, children: [custom]))
        return UIMenu(children: children)
    }

    private var tripMenuElements: [UIMenuElement] {
        let groups = FootprintTrip.yearGroups(trips, calendar: .current)
        let section = { (group: FootprintTrip.YearGroup, inline: Bool) -> UIMenu in
            UIMenu(title: String(group.year), options: inline ? .displayInline : [], children: group.trips.map { trip in
                UIAction(title: trip.name, subtitle: FootprintRange.days(trip.interval), state: self.range == .trip(trip) ? .on : .off) { [weak self] _ in
                    self?.setRange(.trip(trip))
                }
            })
        }
        var elements: [UIMenuElement] = groups.recent.map { section($0, true) }
        if !groups.earlier.isEmpty { elements.append(UIMenu(title: String(localized: "Earlier"), children: groups.earlier.map { section($0, false) })) }
        return elements
    }

    private func chipButton(_ chip: FootprintRangeChip) -> UIButton {
        let selected: Bool, title: String, identifier: String
        var icon: String?
        switch chip {
        case .range(let value):
            selected = value == range
            title = value.title
            if case .trip(let trip) = value {
                icon = "airplane"
                identifier = "footprint-range-trip-\(trip.id)"
            } else {
                identifier = "footprint-range-\(value.key)"
            }
        case .trips(let count):
            if case .trip(let trip) = range { selected = true; title = trip.name } else { selected = false; title = String(localized: "Trips · \(count)") }
            icon = "airplane"
            identifier = "footprint-range-trips"
        case .custom:
            if case .custom = range { selected = true; title = range.title } else { selected = false; title = String(localized: "Custom…") }
            identifier = "footprint-range-custom"
        }
        var configuration: UIButton.Configuration = selected ? .prominentGlass() : .glass()
        configuration.cornerStyle = .capsule
        configuration.title = title
        configuration.titleLineBreakMode = .byTruncatingTail
        if let icon { configuration.image = MusubiIcon.glyph(for: icon, side: 15) }
        configuration.imagePadding = Spacing.xs
        if !selected { configuration.baseForegroundColor = .label }
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .systemFont(ofSize: UIFont.appPreferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
            return attributes
        }
        let button = UIButton(configuration: configuration)
        if selected { button.tintColor = .accent }
        button.accessibilityIdentifier = identifier
        if selected { button.accessibilityTraits.insert(.selected) }
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        switch chip {
        case .range(let value): button.addAction(UIAction { [weak self] _ in self?.setRange(value) }, for: .primaryActionTriggered)
        case .trips:
            button.menu = UIMenu(children: tripMenuElements)
            button.showsMenuAsPrimaryAction = true
        case .custom: button.addAction(UIAction { [weak self] _ in self?.presentCustomRange() }, for: .primaryActionTriggered)
        }
        return button
    }
}

extension FootprintBrowserViewController {
    func presentCustomRange() {
        let picker = FootprintRangePickerController(range: range, trips: trips, recordedDays: Set(data.visits.flatMap(\.dates)),
                                                    firstDay: data.stats.first ?? .now)
        picker.onPick = { [weak self] in self?.setRange($0) }
        let navigation = NavigationController(rootViewController: picker)
        navigation.sheetPresentationController?.detents = [.large()]
        var top: UIViewController = self
        while let presented = top.presentedViewController { top = presented }
        top.present(navigation, animated: true)
    }
}
