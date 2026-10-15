import LedgerDomain
import MapKit
import SwiftUI
import UIKit

final class FootprintDataViewController: UIViewController, UICollectionViewDelegate {
    enum Section: Hashable { case storage, history, zones }
    enum Item: Hashable { case storage, compress, simplify, zone(EntityID), addZone }

    private let recorder = FootprintRecorder.shared
    private var storage = FootprintStorage()
    private var settings = FootprintSettings()
    private var loadedRevision: Int?
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!

    init() {
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Storage & Privacy")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        setUpCollectionView()
    }

    override func updateProperties() {
        super.updateProperties()
        settings = recorder.settings
        if loadedRevision != recorder.revision {
            loadedRevision = recorder.revision
            Task { [weak self, recorder] in
                let storage = await recorder.storage()
                self?.storage = storage
                self?.reload()
            }
        }
        reload()
    }

    private func setUpCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [unowned self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            configuration.backgroundColor = .pageBackground
            let section = dataSource.sectionIdentifier(for: index)
            configuration.headerMode = section.flatMap(header) == nil ? .none : .supplementary
            configuration.footerMode = section.flatMap(footer) == nil ? .none : .supplementary
            configuration.trailingSwipeActionsConfigurationProvider = { [unowned self] indexPath in
                guard case .zone(let id) = dataSource.itemIdentifier(for: indexPath) else { return nil }
                let remove = UIContextualAction(style: .destructive, title: String(localized: "Remove")) { [weak self] _, _, done in
                    self?.removeZone(id)
                    done(true)
                }
                remove.image = MusubiIcon.uiImage(for: "trash")?.withRenderingMode(.alwaysTemplate)
                return UISwipeActionsConfiguration(actions: [remove])
            }
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .pageBackground
        collectionView.delegate = self
        view.addSubview(collectionView)
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in configure(cell, item) }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, item in
            view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: item)
        }
        let caption = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { _, _, _ in }
        let footerCaption = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { _, _, _ in }
        dataSource.supplementaryViewProvider = { [unowned self] view, kind, indexPath in
            let isHeader = kind == UICollectionView.elementKindSectionHeader
            let cell = view.dequeueConfiguredReusableSupplementary(using: isHeader ? caption : footerCaption, for: indexPath)
            var configuration: UIListContentConfiguration = isHeader ? .header() : .footer()
            configuration.text = dataSource.sectionIdentifier(for: indexPath.section).flatMap(isHeader ? header : footer)
            cell.contentConfiguration = configuration
            return cell
        }
    }

    private func reload() {
        guard let dataSource else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.storage, .history, .zones])
        snapshot.appendItems([.storage], toSection: .storage)
        snapshot.appendItems([.compress, .simplify], toSection: .history)
        snapshot.appendItems(settings.privacyZones.map { .zone($0.id) } + [.addZone], toSection: .zones)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().itemIdentifiers.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func header(_ section: Section) -> String? {
        switch section {
        case .history: String(localized: "Keep History")
        case .zones: String(localized: "Privacy Zones")
        default: nil
        }
    }

    private func footer(_ section: Section) -> String? {
        switch section {
        case .history: String(localized: "Simplified tracks keep their shape on every map. Cities and trips are never trimmed.")
        case .zones: String(localized: "Exported files leave out the path inside these zones. Your own maps still show it.")
        default: nil
        }
    }

    private func configure(_ cell: UICollectionViewListCell, _ item: Item) {
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .cardBackground
        cell.backgroundConfiguration = background
        cell.accessories = []
        switch item {
        case .storage:
            let storage = storage
            cell.contentConfiguration = UIHostingConfiguration { FootprintStorageSummary(storage: storage) }
        case .compress:
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Compress Tracks"), subtitle: String(localized: "See how much space it saves first"), symbol: "internaldrive",
                        color: .accentColor, chevron: true)
            }
        case .simplify:
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Simplify Old Tracks"), subtitle: String(localized: "Thin out tracks once they are old"), symbol: "clock", color: .kin)
            }
            cell.accessories = [.customView(configuration: .init(customView: menuButton(settings.simplifyAfter.title, historyMenu(), identifier: "footprint-simplify"),
                                                                 placement: .trailing()))]
        case .zone(let id):
            guard let zone = settings.privacyZones.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(zone.name, symbol: "hand.raised", color: .kin)
            }
            cell.accessories = [.customView(configuration: .init(customView: menuButton(Self.radius(zone.radius), zoneMenu(zone), identifier: "footprint-zone"),
                                                                 placement: .trailing()))]
        case .addZone:
            let places = availablePlaces
            cell.contentConfiguration = UIHostingConfiguration {
                AddZoneRow(places: places, onPlace: { [weak self] place in
                    self?.add(PrivacyZone(id: EntityID(), name: place.title, center: place.center, radius: max(300, place.radius)))
                }, onMap: { [weak self] in self?.pickOnMap() })
            }
        }
    }

    private func menuButton(_ title: String, _ menu: UIMenu, identifier: String) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.image = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(scale: .small))
        configuration.imagePlacement = .trailing
        configuration.imagePadding = Spacing.xs
        configuration.baseForegroundColor = .secondaryLabel
        configuration.contentInsets = .zero
        let button = UIButton(configuration: configuration)
        button.menu = menu
        button.showsMenuAsPrimaryAction = true
        button.accessibilityIdentifier = identifier
        return button
    }

    private func historyMenu() -> UIMenu {
        UIMenu(options: .singleSelection, children: TrackHistory.allCases.map { history in
            UIAction(title: history.title, state: settings.simplifyAfter == history ? .on : .off) { [weak self] _ in
                self?.recorder.settings.simplifyAfter = history
                self?.setNeedsUpdateProperties()
            }
        })
    }

    private func zoneMenu(_ zone: PrivacyZone) -> UIMenu {
        let radii = UIMenu(options: [.displayInline, .singleSelection], children: PrivacyZone.radii.map { radius in
            UIAction(title: Self.radius(radius), state: zone.radius == radius ? .on : .off) { [weak self] _ in self?.update(zone.id) { $0.radius = radius } }
        })
        let remove = UIAction(title: String(localized: "Remove"), musubi: "trash", attributes: .destructive) { [weak self] _ in
            self?.removeZone(zone.id)
        }
        return UIMenu(children: [radii, UIMenu(options: .displayInline, children: [remove])])
    }

    private var availablePlaces: [FrequentPlace] {
        let taken = Set(settings.privacyZones.map(\.center))
        return recorder.places.filter { $0.state == .confirmed && !taken.contains($0.center) }
    }

    private func add(_ zone: PrivacyZone) {
        recorder.settings.privacyZones.append(zone)
        setNeedsUpdateProperties()
    }

    private func removeZone(_ id: EntityID) {
        recorder.settings.privacyZones.removeAll { $0.id == id }
        setNeedsUpdateProperties()
    }

    private func update(_ id: EntityID, _ change: (inout PrivacyZone) -> Void) {
        guard let index = recorder.settings.privacyZones.firstIndex(where: { $0.id == id }) else { return }
        change(&recorder.settings.privacyZones[index])
        setNeedsUpdateProperties()
    }

    private func pickOnMap() {
        weak var chooser: PlaceChooserViewController?
        let controller = PlaceChooserViewController(query: "", coordinate: nil, region: nil, startRegion: nil, search: { hint in
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = hint.name
            request.resultTypes = [.pointOfInterest, .address]
            if let region = chooser?.visibleRegion { request.region = region }
            let items = try? await MKLocalSearch(request: request).start().mapItems
            return (items ?? []).compactMap(PlaceSearch.makeCandidate)
        }, onSelect: { [weak self] candidate in
            self?.dismiss(animated: true) {
                self?.add(PrivacyZone(id: EntityID(), name: candidate.name, center: GeoPoint(latitude: candidate.latitude, longitude: candidate.longitude), radius: 300))
            }
        }, onCancel: { [weak self] in self?.dismiss(animated: true) })
        chooser = controller
        present(controller, animated: true)
    }

    private static func radius(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .asProvided))
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath) == .compress
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard dataSource.itemIdentifier(for: indexPath) == .compress else { return }
        let sheet = UIHostingController(rootView: FootprintCompressSheet(storage: storage))
        present(sheet, animated: true)
    }
}

private struct AddZoneRow: View {
    var places: [FrequentPlace]
    var onPlace: (FrequentPlace) -> Void
    var onMap: () -> Void

    var body: some View {
        Menu {
            if !places.isEmpty {
                Section {
                    ForEach(places) { place in
                        Button(verbatim: place.title, menuMusubi: place.kind.symbol) { onPlace(place) }
                    }
                }
            }
            Button("Pick on Map", menuMusubi: "map", action: onMap)
        } label: {
            TileRow(String(localized: "Add Zone"), symbol: "plus", color: .accentColor)
        }
        .accessibilityIdentifier("footprint-add-zone")
    }
}

extension TrackHistory {
    var title: String {
        switch self {
        case .never: String(localized: "Never")
        case .year: String(localized: "After 1 Year")
        case .quarter: String(localized: "After 90 Days")
        }
    }
}
