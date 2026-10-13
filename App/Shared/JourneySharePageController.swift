import LedgerDomain
import MapKit
import UIKit

final class JourneySharePageController: UIViewController {
    enum Item: Hashable { case summary, map, day(String), event(String), empty(String) }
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
    private var days: [JourneyMapDay]
    private var range: String
    private var visible: [JourneyMapDay] { days.filter { date == nil || $0.date == date } }
    private var events: [String: JourneyMapDay.Event] = [:]
    private var estimates: [String: String] = [:]
    private var routeLoading: Task<Void, Never>?
    private var directions: MKDirections?
    private var source: UICollectionViewDiffableDataSource<String, Item>?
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
        if isViewLoaded { apply(); if view.window != nil, date != nil { loadEstimates() } }
    }

    private func layout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { index, environment in
            if index == 1 {
                let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(170))
                let section = NSCollectionLayoutSection(group: .horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)]))
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 12, trailing: 16)
                return section
            }
            var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            config.backgroundColor = .clear
            config.showsSeparators = index > 1
            let section = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            section.contentInsets.top = 0
            section.contentInsets.bottom = index == 0 ? 4 : 12
            return section
        }
    }

    private func configureSource() {
        let row = UICollectionView.CellRegistration<JourneyShareListCell, Item> { [weak self] cell, _, item in self?.configure(cell, item) }
        let map = UICollectionView.CellRegistration<JourneyShareMapCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.map.apply(days: visible, overview: date == nil, dayNumbers: dayNumbers)
            cell.accessibilityIdentifier = "shared-journey-map-card"
        }
        source = UICollectionViewDiffableDataSource<String, Item>(collectionView: collection) { view, index, item in
            if item == .map { return view.dequeueConfiguredReusableCell(using: map, for: index, item: item) }
            return view.dequeueConfiguredReusableCell(using: row, for: index, item: item)
        }
    }

    private var dayNumbers: [String: Int] { Dictionary(uniqueKeysWithValues: days.enumerated().map { ($0.element.date, $0.offset + 1) }) }

    private func apply() {
        events = Dictionary(visible.flatMap(\.events).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var snapshot = NSDiffableDataSourceSnapshot<String, Item>()
        snapshot.appendSections(["summary", "map"])
        snapshot.appendItems([.summary], toSection: "summary")
        if visible.contains(where: { !$0.located.isEmpty }) { snapshot.appendItems([.map], toSection: "map") }
        for day in visible {
            snapshot.appendSections([day.date])
            if date == nil { snapshot.appendItems([.day(day.date)], toSection: day.date) }
            snapshot.appendItems(day.events.isEmpty ? [.empty(day.date)] : day.events.map { .event($0.id) }, toSection: day.date)
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        source?.apply(snapshot, animatingDifferences: false)
    }

    private func configure(_ cell: JourneyShareListCell, _ item: Item) {
        var content = cell.defaultContentConfiguration()
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
        content.textToSecondaryTextVerticalPadding = 3
        content.secondaryTextProperties.font = .preferredFont(forTextStyle: .caption1)
        content.textProperties.numberOfLines = 0
        content.secondaryTextProperties.numberOfLines = 0
        cell.accessories = []
        cell.accessibilityIdentifier = nil
        var background = UIBackgroundConfiguration.listGroupedCell()
        background.backgroundColor = .cardBackground
        switch item {
        case .summary:
            content.text = date.map(Self.dateLabel)
                ?? [range, String(localized: "\(days.count) days")].filter { !$0.isEmpty }.joined(separator: " · ")
            content.textProperties.font = .preferredFont(forTextStyle: .subheadline)
            content.textProperties.color = .secondaryLabel
            background.backgroundColor = .clear
        case .day(let date):
            content.text = [String(localized: "Day \(dayNumbers[date] ?? 1)"), Self.dateLabel(date)].joined(separator: " · ")
            content.textProperties.font = .preferredFont(forTextStyle: .headline)
            content.textProperties.color = JourneyShareMapView.color(dayNumbers[date] ?? 1)
            cell.accessories = [.disclosureIndicator()]
            cell.accessibilityIdentifier = "shared-journey-day-\(date)"
        case .event(let id):
            guard let event = events[id] else { return }
            content.text = event.plan.title
            content.secondaryText = [event.time, Self.roleName(event.role), event.place?.name == event.plan.title ? nil : event.place?.name, date == nil ? nil : event.place?.address,
                                     date == nil ? nil : estimates[id]].compactMap { $0 }.joined(separator: " · ")
            content.textProperties.font = .preferredFont(.subheadline, weight: .semibold)
            cell.setPlanKind(event.plan.kind)
            if event.place != nil { cell.accessories.append(.disclosureIndicator()) }
            cell.accessibilityIdentifier = "shared-journey-stop-\(id)"
        case .empty:
            content.text = String(localized: "No plans yet")
            content.textProperties.color = .secondaryLabel
        case .map: break
        }
        cell.contentConfiguration = content
        cell.backgroundConfiguration = background
    }

    static func dateLabel(_ date: String) -> String {
        guard let components = LocalClock.day(date) else { return date }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let instant = calendar.date(from: components) else { return date }
        let formatter = DateFormatter()
        formatter.timeZone = .gmt
        formatter.setLocalizedDateFormatFromTemplate("MMMdEEE")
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

    private func loadEstimates() {
        guard routeLoading == nil else { return }
        let legs = visible.flatMap(\.legs).filter { estimates[$0.to.id] == nil }
        routeLoading = Task { [weak self] in
            for leg in legs {
                guard !Task.isCancelled, let self else { return }
                let description: String
                if let kind = leg.transport {
                    description = [Self.transportName(kind), leg.plannedDuration.map(Self.duration)].compactMap { $0 }.joined(separator: " · ")
                } else { description = await estimate(leg) }
                guard !Task.isCancelled else { return }
                estimates[leg.to.id] = description
                if var snapshot = source?.snapshot(), snapshot.itemIdentifiers.contains(.event(leg.to.id)) {
                    snapshot.reconfigureItems([.event(leg.to.id)])
                    await source?.apply(snapshot, animatingDifferences: false)
                }
            }
            self?.routeLoading = nil
        }
    }
    private func estimate(_ leg: JourneyMapDay.Leg) async -> String {
        guard let from = leg.from.place, let to = leg.to.place else { return String(localized: "Route unavailable") }
        let start = CLLocation(latitude: from.latitude, longitude: from.longitude)
        let end = CLLocation(latitude: to.latitude, longitude: to.longitude)
        var times: [TravelMode: TimeInterval] = [:]
        for mode in TravelLeg.modesToRequest(distance: start.distance(from: end)) {
            guard !Task.isCancelled else { return "" }
            let request = MKDirections.Request()
            request.source = MKMapItem(location: start, address: nil)
            request.destination = MKMapItem(location: end, address: nil)
            request.transportType = mode == .walk ? .walking : mode == .car ? .automobile : .transit
            let directions = MKDirections(request: request)
            self.directions = directions
            if let eta = try? await directions.calculateETA() { times[mode] = eta.expectedTravelTime }
        }
        guard let mode = TravelLeg.pick(times), let time = times[mode] else { return String(localized: "Route unavailable") }
        let name: String = switch mode {
        case .walk: String(localized: "Walk")
        case .car: String(localized: "Drive")
        case .transit: String(localized: "Transit")
        }
        return String(localized: "Suggested: \(name) · \(Self.duration(time))")
    }

    private static func transportName(_ kind: PlanKind) -> String {
        switch kind {
        case .flight: String(localized: "Flight")
        case .train: String(localized: "Train")
        case .bus: String(localized: "Bus")
        default: String(localized: "Transit")
        }
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute]
        formatter.unitsStyle = .short
        return formatter.string(from: seconds) ?? ""
    }

}

extension JourneySharePageController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard canSelectItem?() != false else { return }
        switch source?.itemIdentifier(for: indexPath) {
        case .day(let date): onDay?(date)
        case .map:
            let map = JourneyShareMapController(days: visible, overview: date == nil, dayNumbers: dayNumbers)
            map.onDay = onDay
            present(UINavigationController(rootViewController: map), animated: true)
        case .event(let id):
            guard let event = events[id], let place = event.place else { return }
            let sheet = UIAlertController(title: event.plan.title, message: [place.name, place.address].compactMap { $0 }.joined(separator: "\n"), preferredStyle: .actionSheet)
            sheet.addAction(UIAlertAction(title: String(localized: "Open in Maps"), style: .default) { _ in
                let item = MKMapItem(location: CLLocation(latitude: place.latitude, longitude: place.longitude), address: nil)
                item.name = place.name
                item.openInMaps()
            })
            sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            sheet.popoverPresentationController?.sourceView = collectionView.cellForItem(at: indexPath)
            present(sheet, animated: true)
        default: break
        }
    }
}
