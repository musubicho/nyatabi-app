import LedgerDomain
import MapKit
import SwiftUI
import UIKit

final class JourneySharePageController: UIViewController {
    enum Item: Hashable { case summary, map, day(String), leg(String), event(String), empty(String) }
    let date: String?
    var itineraryScrollView: UIScrollView { loadViewIfNeeded(); return collection }
    var topOverlayHeight: CGFloat = 0 {
        didSet {
            guard isViewLoaded, oldValue != topOverlayHeight else { return }
            let offset = collection.contentOffset
            collection.contentInset.top = topOverlayHeight
            collection.verticalScrollIndicatorInsets.top = topOverlayHeight
            collection.contentOffset.y = offset.y - (topOverlayHeight - oldValue)
        }
    }
    var canSelectItem: (() -> Bool)?
    var onDay: ((String) -> Void)?
    var onRefresh: (() -> Void)?
    var visible: [JourneyMapDay] { days.filter { date == nil || $0.date == date } }
    var estimates: [String: JourneyShareEstimate] = [:]
    var unavailableLegs: Set<String> = []
    var routeLoading: Task<Void, Never>?
    var directions: MKDirections?
    var source: UICollectionViewDiffableDataSource<String, Item>?
    private var days: [JourneyMapDay]
    private var range: String
    private var events: [String: JourneyMapDay.Event] = [:]
    private var legs: [String: JourneyMapDay.Leg] = [:]
    private lazy var collection = UICollectionView(frame: .zero, collectionViewLayout: layout())

    init(date: String?, days: [JourneyMapDay], range: String) {
        self.date = date
        self.days = days
        self.range = range
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        collection.backgroundColor = .clear
        collection.contentInset.top = topOverlayHeight
        collection.verticalScrollIndicatorInsets.top = topOverlayHeight
        collection.delegate = self
        collection.accessibilityIdentifier = "shared-journey-page-\(date ?? "overview")"
        collection.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collection)
        NSLayoutConstraint.activate([
            collection.topAnchor.constraint(equalTo: view.topAnchor), collection.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collection.leadingAnchor.constraint(equalTo: view.leadingAnchor), collection.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        if onRefresh != nil {
            let refresh = UIRefreshControl()
            refresh.addAction(UIAction { [weak self] _ in self?.onRefresh?() }, for: .valueChanged)
            collection.refreshControl = refresh
        }
        configureSource()
        apply()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if date != nil { loadEstimates() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stopLoading()
    }

    func stopLoading() {
        routeLoading?.cancel(); routeLoading = nil; directions?.cancel()
        if isViewLoaded { collection.refreshControl?.endRefreshing() }
    }

    func update(days: [JourneyMapDay], range: String) {
        stopLoading()
        self.days = days
        self.range = range
        estimates = [:]
        unavailableLegs = []
        if isViewLoaded { apply(); if view.window != nil, date != nil { loadEstimates() } }
    }

    private func layout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            if index < 2 {
                let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: index == 0 ? .estimated(66) : .absolute(170))
                let section = NSCollectionLayoutSection(group: .horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)]))
                if index == 1 { section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Spacing.l, bottom: Spacing.m, trailing: Spacing.l) }
                return section
            }
            var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            config.backgroundColor = .clear
            config.headerMode = self?.date == nil ? .firstItemInSection : .none
            config.itemSeparatorHandler = { [weak self] indexPath, configuration in self?.separators(at: indexPath, configuration) ?? configuration }
            let section = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            section.contentInsets.top = 0
            section.contentInsets.bottom = Spacing.m
            return section
        }
    }

    private func separators(at indexPath: IndexPath, _ configuration: UIListSeparatorConfiguration) -> UIListSeparatorConfiguration {
        var configuration = configuration
        guard let source, let item = source.itemIdentifier(for: indexPath) else { return configuration }
        let next = source.itemIdentifier(for: IndexPath(item: indexPath.item + 1, section: indexPath.section))
        if case .leg = item {
            configuration.topSeparatorVisibility = .hidden
            configuration.bottomSeparatorVisibility = .hidden
        } else if case .leg? = next {
            configuration.bottomSeparatorVisibility = .hidden
        }
        return configuration
    }

    private func configureSource() {
        let row = UICollectionView.CellRegistration<JourneyShareListCell, Item> { [weak self] cell, _, item in self?.configure(cell, item) }
        let summary = UICollectionView.CellRegistration<JourneyShareSummaryCell, Item> { [weak self] cell, _, _ in self?.configure(cell) }
        let header = UICollectionView.CellRegistration<JourneyShareDayHeaderCell, String> { [weak self] cell, _, date in
            guard let self, let day = days.first(where: { $0.date == date }) else { return }
            let number = dayNumbers[date] ?? 1
            cell.configure(number: number, color: JourneyShareStyle.dayColor(number), title: Self.dateLabel(date), count: String(localized: "\(day.events.count) stops"))
            cell.onSelect = { [weak self] in
                guard let self, canSelectItem?() != false else { return }
                onDay?(date)
            }
            cell.accessibilityIdentifier = "shared-journey-day-\(date)"
        }
        let leg = UICollectionView.CellRegistration<JourneyShareLegCell, String> { [weak self] cell, _, id in
            guard let self else { return }
            let unavailable = unavailableLegs.contains(id)
            cell.configure(text: unavailable ? String(localized: "Route unavailable") : estimates[id]?.label, symbol: estimates[id]?.symbol)
        }
        let map = UICollectionView.CellRegistration<JourneyShareMapCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.map.apply(days: visible, overview: date == nil, dayNumbers: dayNumbers)
            cell.accessibilityIdentifier = "shared-journey-map-card"
        }
        source = UICollectionViewDiffableDataSource<String, Item>(collectionView: collection) { view, index, item in
            switch item {
            case .summary: view.dequeueConfiguredReusableCell(using: summary, for: index, item: item)
            case .map: view.dequeueConfiguredReusableCell(using: map, for: index, item: item)
            case .day(let date): view.dequeueConfiguredReusableCell(using: header, for: index, item: date)
            case .leg(let id): view.dequeueConfiguredReusableCell(using: leg, for: index, item: id)
            case .event, .empty: view.dequeueConfiguredReusableCell(using: row, for: index, item: item)
            }
        }
    }

    private var dayNumbers: [String: Int] { Dictionary(uniqueKeysWithValues: days.enumerated().map { ($0.element.date, $0.offset + 1) }) }

    private func apply() {
        events = Dictionary(visible.flatMap(\.events).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        legs = date == nil ? [:] : Dictionary(visible.flatMap(\.legs).map { ($0.to.id, $0) }, uniquingKeysWith: { first, _ in first })
        var snapshot = NSDiffableDataSourceSnapshot<String, Item>()
        snapshot.appendSections(["summary", "map"])
        snapshot.appendItems([.summary], toSection: "summary")
        if visible.contains(where: { !$0.located.isEmpty }) { snapshot.appendItems([.map], toSection: "map") }
        for day in visible {
            snapshot.appendSections([day.date])
            if date == nil { snapshot.appendItems([.day(day.date)], toSection: day.date) }
            let rows: [Item] = day.events.flatMap { event in legs[event.id] == nil ? [.event(event.id)] : [.leg(event.id), .event(event.id)] }
            snapshot.appendItems(rows.isEmpty ? [.empty(day.date)] : rows, toSection: day.date)
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        source?.apply(snapshot, animatingDifferences: false)
    }

    private func configure(_ cell: JourneyShareSummaryCell) {
        let stops = String(localized: "\(visible.reduce(0) { $0 + $1.events.count }) stops")
        guard let date else {
            let length = String(localized: "\(days.count) days")
            cell.configure(title: range.isEmpty ? length : range, subtitle: range.isEmpty ? stops : [length, stops].joined(separator: " · "), day: nil)
            return
        }
        let number = dayNumbers[date] ?? 1
        let position = days.count > 1 ? String(localized: "Day \(number) of \(days.count)") : nil
        cell.configure(title: Self.dateLabel(date), subtitle: [position, stops].compactMap { $0 }.joined(separator: " · "),
                       day: (number, JourneyShareStyle.dayColor(number)))
    }

    private func configure(_ cell: JourneyShareListCell, _ item: Item) {
        var content = cell.defaultContentConfiguration()
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: Spacing.m, bottom: 10, trailing: Spacing.m)
        content.textToSecondaryTextVerticalPadding = 2
        content.textProperties.font = .preferredFont(.subheadline, weight: .semibold)
        content.secondaryTextProperties.font = .appPreferredFont(forTextStyle: .caption1)
        content.secondaryTextProperties.color = .secondaryLabel
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        cell.accessories = []
        cell.accessibilityIdentifier = nil
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = .cardBackground
        switch item {
        case .event(let id):
            guard let event = events[id] else { return }
            content.text = event.plan.title
            let detail = [Self.roleName(event.role), event.place?.name == event.plan.title ? nil : event.place?.name].compactMap { $0 }
            content.secondaryText = detail.isEmpty ? nil : detail.joined(separator: " · ")
            let number = dayNumbers[event.date] ?? 1
            let stop = date == nil ? nil : event.number.map { (number: $0, color: JourneyShareStyle.dayColor(number)) }
            cell.setPlan(kind: event.plan.kind, stop: stop, time: event.time, disclosure: date != nil && event.place != nil)
            cell.accessibilityIdentifier = "shared-journey-stop-\(id)"
        case .empty:
            content.text = String(localized: "No plans yet")
            content.textProperties.font = .appPreferredFont(forTextStyle: .subheadline)
            content.textProperties.color = .secondaryLabel
        case .summary, .map, .day, .leg: break
        }
        cell.contentConfiguration = content
        cell.backgroundConfiguration = background
    }

    static func dateLabel(_ date: String) -> String { label(date, template: "MMMdEEE") }

    static func shortDateLabel(_ date: String) -> String { label(date, template: "MMMd") }

    private static func label(_ date: String, template: String) -> String {
        guard let components = LocalClock.day(date) else { return date }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let instant = calendar.date(from: components) else { return date }
        let formatter = DateFormatter()
        formatter.timeZone = .gmt
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: instant)
    }

    private static func roleName(_ role: JourneyMapDay.Role) -> String? {
        switch role {
        case .visit: nil
        case .departure: String(localized: "Departure")
        case .arrival: String(localized: "Arrival")
        case .checkIn: String(localized: "Check-in")
        case .checkOut: String(localized: "Check-out")
        case .stay: String(localized: "Stay")
        }
    }

    private func showPlace(_ event: JourneyMapDay.Event, _ place: Place) {
        let number = dayNumbers[event.date] ?? 1
        let subtitle = [Self.roleName(event.role) ?? PlanStyle.label(for: event.plan.kind), Self.dateLabel(event.date), event.time].compactMap { $0 }
        var route: JourneySharePlaceSheet.Route?
        if let estimate = estimates[event.id], estimate.suggested, let duration = estimate.duration, let from = legs[event.id]?.from {
            route = .init(title: String(localized: "\(estimate.mode) from \(from.plan.title)"), duration: duration, symbol: estimate.symbol)
        }
        let sheet = JourneySharePlaceSheet(
            title: event.plan.title, subtitle: subtitle.joined(separator: " · "), symbol: PlanStyle.symbol(for: event.plan.kind),
            stop: event.number.map { ($0, Color(uiColor: JourneyShareStyle.dayColor(number))) },
            placeName: place.name, address: place.address, route: route,
            onOpen: {
                let item = MKMapItem(location: CLLocation(latitude: place.latitude, longitude: place.longitude), address: nil)
                item.name = place.name
                item.openInMaps()
            },
            onClose: { [weak self] in self?.dismiss(animated: true) })
        let host = UIHostingController(rootView: sheet)
        host.view.backgroundColor = .pageBackground
        let height = host.sizeThatFits(in: CGSize(width: view.bounds.width, height: .greatestFiniteMagnitude)).height
        host.sheetPresentationController?.detents = [.custom { _ in height }]
        host.sheetPresentationController?.prefersGrabberVisible = true
        present(host, animated: true)
    }
}

extension JourneySharePageController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch source?.itemIdentifier(for: indexPath) {
        case .map: true
        case .event(let id): date != nil && events[id]?.place != nil
        default: false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard canSelectItem?() != false else { return }
        switch source?.itemIdentifier(for: indexPath) {
        case .map:
            let map = JourneyShareMapController(days: visible, overview: date == nil, dayNumbers: dayNumbers)
            map.onDay = onDay
            present(UINavigationController(rootViewController: map), animated: true)
        case .event(let id):
            guard let event = events[id], let place = event.place else { return }
            showPlace(event, place)
        default: break
        }
    }
}
