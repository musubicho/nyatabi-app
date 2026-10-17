import LedgerDomain
import MapKit
import SwiftUI
import UIKit

final class FrequentPlacesViewController: UIViewController, UICollectionViewDelegate, MKMapViewDelegate {
    enum Section: Hashable { case map, suggested, homes, mine, learn }
    enum Item: Hashable { case map, suggestion(EntityID), actions(EntityID), home(EntityID), addHome, place(EntityID), empty, learn }

    private let recorder = FootprintRecorder.shared
    private var places: [FrequentPlace] = []
    private var suggestPlaces = true
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let mapView = MKMapView()
    private let learnSwitch = UISwitch()
    private var actionRows: [EntityID: UIStackView] = [:]

    init() {
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Frequent Places")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in self?.pinPlace() })
        navigationItem.rightBarButtonItem?.accessibilityLabel = String(localized: "Add Place")
        mapView.delegate = self
        mapView.isUserInteractionEnabled = false
        mapView.pointOfInterestFilter = .excludingAll
        learnSwitch.accessibilityIdentifier = "footprint-suggest-places"
        learnSwitch.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            recorder.settings.suggestPlaces = learnSwitch.isOn
        }, for: .valueChanged)
        setUpCollectionView()
    }

    override func updateProperties() {
        super.updateProperties()
        places = recorder.places.filter { $0.state != .dismissed }
        suggestPlaces = recorder.settings.suggestPlaces
        reload()
        updateMap()
    }

    private func setUpCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [unowned self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            configuration.backgroundColor = .pageBackground
            let section = dataSource.sectionIdentifier(for: index)
            configuration.headerMode = section.flatMap(header) == nil ? .none : .supplementary
            configuration.footerMode = section.flatMap(footer) == nil ? .none : .supplementary
            configuration.itemSeparatorHandler = { [unowned self] indexPath, separator in
                var separator = separator
                if case .suggestion = dataSource.itemIdentifier(for: indexPath) { separator.bottomSeparatorVisibility = .hidden }
                if case .actions = dataSource.itemIdentifier(for: indexPath) { separator.topSeparatorVisibility = .hidden }
                return separator
            }
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .pageBackground
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let plain = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in configure(cell, item) }
        let hosted = UICollectionView.CellRegistration<HostedViewCell, Item> { [unowned self] cell, _, item in configure(cell, item) }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, item in
            switch item {
            case .map, .actions: view.dequeueConfiguredReusableCell(using: hosted, for: indexPath, item: item)
            default: view.dequeueConfiguredReusableCell(using: plain, for: indexPath, item: item)
            }
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { _, _, _ in }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { _, _, _ in }
        dataSource.supplementaryViewProvider = { [unowned self] view, kind, indexPath in
            let isHeader = kind == UICollectionView.elementKindSectionHeader
            let cell = view.dequeueConfiguredReusableSupplementary(using: isHeader ? header : footer, for: indexPath)
            var configuration: UIListContentConfiguration = isHeader ? .header() : .footer()
            configuration.text = dataSource.sectionIdentifier(for: indexPath.section).flatMap(isHeader ? self.header : self.footer)
            cell.contentConfiguration = configuration
            return cell
        }
    }

    private func reload() {
        guard let dataSource else { return }
        let suggested = places.filter { $0.state == .suggested }
        let homes = places.filter { $0.state == .confirmed && $0.kind == .home }
            .sorted { ($0.periods.last?.start ?? $0.createdAt) > ($1.periods.last?.start ?? $1.createdAt) }
        let mine = places.filter { $0.state == .confirmed && $0.kind != .home }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if !places.isEmpty { snapshot.appendSections([.map]); snapshot.appendItems([.map]) }
        if !suggested.isEmpty {
            snapshot.appendSections([.suggested])
            snapshot.appendItems(suggested.flatMap { [Item.suggestion($0.id), .actions($0.id)] })
        }
        snapshot.appendSections([.homes, .mine, .learn])
        snapshot.appendItems(homes.map { .home($0.id) } + [.addHome], toSection: .homes)
        snapshot.appendItems(mine.isEmpty ? [.empty] : mine.map { .place($0.id) }, toSection: .mine)
        snapshot.appendItems([.learn], toSection: .learn)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().itemIdentifiers.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func header(_ section: Section) -> String? {
        switch section {
        case .suggested: String(localized: "Suggested")
        case .homes: String(localized: "Homes")
        case .mine: String(localized: "Other Places")
        default: nil
        }
    }

    private func footer(_ section: Section) -> String? {
        switch section {
        case .homes: String(localized: "Footprints near a home count as everyday life for the dates you lived there.")
        case .mine: String(localized: "Inside these places only arriving and leaving are saved, so your route still shows where you went. Places stay on this iPhone.")
        default: nil
        }
    }

    private func configure(_ cell: HostedViewCell, _ item: Item) {
        cell.backgroundConfiguration = card()
        switch item {
        case .map: cell.host(mapView, .fill(height: 190))
        case .actions(let id): cell.host(actions(for: id), .trailing)
        default: break
        }
    }

    private func configure(_ cell: UICollectionViewListCell, _ item: Item) {
        cell.backgroundConfiguration = card()
        cell.accessories = []
        switch item {
        case .suggestion(let id):
            guard let place = places.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(place.kind.title, subtitle: String(localized: "You often stay here. Add it to stop recording inside it."), symbol: "mappin", color: .kin)
            }
        case .place(let id):
            guard let place = places.first(where: { $0.id == id }) else { return }
            let radius = Measurement(value: place.radius, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .asProvided))
            let origin = place.origin == .learned ? String(localized: "Learned · \(radius)") : String(localized: "Pinned by you · \(radius)")
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(place.title, subtitle: origin, symbol: place.kind.symbol, color: place.kind == .home ? .accentColor : .secondary, chevron: true)
            }
            cell.accessibilityIdentifier = "frequent-place-\(place.kind.rawValue)"
        case .home(let id):
            guard let place = places.first(where: { $0.id == id }) else { return }
            let current = place.isHome(at: .now)
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(place.title, subtitle: FootprintFormat.periods(place.periods), symbol: "house", color: current ? .accentColor : .secondary, chevron: true)
            }
            cell.accessibilityIdentifier = "frequent-place-home"
        case .addHome:
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Add a Home"), symbol: "plus", color: .accentColor, titleColor: .accentColor)
            }
            cell.accessibilityIdentifier = "frequent-place-add-home"
        case .empty:
            var configuration = UIListContentConfiguration.cell()
            configuration.text = String(localized: "Add a place with + or accept a suggestion.")
            configuration.textProperties.color = .secondaryLabel
            cell.contentConfiguration = configuration
        case .learn:
            learnSwitch.isOn = suggestPlaces
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Suggest Places"), subtitle: String(localized: "From where you often spend the night or the day"), symbol: "sparkles", color: .accentColor)
            }
            cell.accessories = [.customView(configuration: .init(customView: learnSwitch, placement: .trailing()))]
        default:
            break
        }
    }

    private func actions(for id: EntityID) -> UIStackView {
        if let row = actionRows[id] { return row }
        let dismiss = UIButton.capsule(.neutral)
        dismiss.configuration?.title = String(localized: "Not a Regular Place")
        dismiss.addAction(UIAction { [weak self] _ in self?.decide(id, .dismissed) }, for: .primaryActionTriggered)
        let add = UIButton.capsule(.primary)
        add.configuration?.title = String(localized: "Add")
        add.accessibilityIdentifier = "frequent-place-add"
        add.addAction(UIAction { [weak self] _ in self?.decide(id, .confirmed) }, for: .primaryActionTriggered)
        let row = UIStackView(arrangedSubviews: [dismiss, add])
        row.spacing = Spacing.s
        actionRows[id] = row
        return row
    }

    private func decide(_ id: EntityID, _ state: FrequentPlace.State) {
        guard var place = places.first(where: { $0.id == id }) else { return }
        place.state = state
        recorder.savePlace(place)
    }

    private func card() -> UIBackgroundConfiguration {
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .cardBackground
        return background
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .place, .home, .addHome: return true
        default: return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .place(let id): navigationController?.pushViewController(PlaceDetailViewController(placeId: id), animated: true)
        case .home(let id):
            guard let place = places.first(where: { $0.id == id }) else { return }
            navigationController?.pushViewController(HomePeriodViewController(home: place), animated: true)
        case .addHome: navigationController?.pushViewController(AddHomeViewController(), animated: true)
        default: break
        }
    }

    private func pinPlace() {
        let region = recorder.places.first.map { MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: $0.center.latitude, longitude: $0.center.longitude),
                                                                  latitudinalMeters: 3_000, longitudinalMeters: 3_000) }
        weak var chooser: PlaceChooserViewController?
        let controller = PlaceChooserViewController(query: "", coordinate: nil, region: region, startRegion: nil, search: { hint in
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = hint.name
            request.resultTypes = [.pointOfInterest, .address]
            if let region = chooser?.visibleRegion { request.region = region }
            let items = try? await MKLocalSearch(request: request).start().mapItems
            return (items ?? []).compactMap(PlaceSearch.makeCandidate)
        }, onSelect: { [weak self] candidate in
            self?.dismiss(animated: true) { self?.pinned(candidate) }
        }, onCancel: { [weak self] in self?.dismiss(animated: true) })
        chooser = controller
        present(controller, animated: true)
    }

    private func pinned(_ candidate: Candidate) {
        let hasHome = recorder.places.contains { $0.kind == .home && $0.state == .confirmed }
        let place = FrequentPlace(id: EntityID(), kind: hasHome ? .other : .home, name: nil, center: GeoPoint(latitude: candidate.latitude, longitude: candidate.longitude),
                                  radius: 150, origin: .pinned, state: .confirmed, createdAt: Date())
        recorder.savePlace(place)
        navigationController?.pushViewController(PlaceDetailViewController(placeId: place.id), animated: true)
    }

    private func updateMap() {
        mapView.removeOverlays(mapView.overlays)
        let circles = places.map { place in
            let circle = MKCircle(center: CLLocationCoordinate2D(latitude: place.center.latitude, longitude: place.center.longitude), radius: place.radius)
            circle.title = place.state.rawValue
            return circle
        }
        mapView.addOverlays(circles)
        guard let first = circles.first else { return }
        let rect = circles.dropFirst().reduce(first.boundingMapRect) { $0.union($1.boundingMapRect) }
        mapView.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 56, left: 80, bottom: 56, right: 80), animated: false)
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        let renderer = MKCircleRenderer(overlay: overlay)
        let suggested = overlay.title == FrequentPlace.State.suggested.rawValue
        let color: UIColor = suggested ? .kin : .tintColor
        renderer.fillColor = color.withAlphaComponent(0.12)
        renderer.strokeColor = color
        renderer.lineWidth = 2
        if suggested { renderer.lineDashPattern = [5, 4] }
        return renderer
    }
}
