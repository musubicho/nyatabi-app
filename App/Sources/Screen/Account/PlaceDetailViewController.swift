import LedgerDomain
import MapKit
import UIKit

final class PlaceDetailViewController: UIViewController, UICollectionViewDelegate {
    enum Section: Hashable { case details, delete }
    enum Item: Hashable { case kind, name, radius, location, delete }

    private static let radii: [Double] = [100, 150, 250]

    private let placeId: EntityID
    private let recorder = FootprintRecorder.shared
    private var place: FrequentPlace?
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private weak var nameCell: SettingsTextFieldCell?
    private let nameLabel = UILabel()

    init(placeId: EntityID) {
        self.placeId = placeId
        super.init(nibName: nil, bundle: nil)
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "checkmark"), primaryAction: UIAction { [weak self] _ in
            self?.view.endEditing(true)
            self?.dismiss(animated: true)
        })
        navigationItem.rightBarButtonItem?.style = .done
        navigationItem.rightBarButtonItem?.accessibilityLabel = String(localized: "Done")
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "frequent-place-done"
        nameLabel.text = String(localized: "Name")
        nameLabel.font = .appPreferredFont(forTextStyle: .body)
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        setUpCollectionView()
    }

    override func updateProperties() {
        super.updateProperties()
        place = recorder.places.first { $0.id == placeId }
        title = place?.title
        nameCell?.field.placeholder = place?.kind.title
        guard let dataSource else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if place != nil {
            snapshot.appendSections([.details, .delete])
            snapshot.appendItems([.kind, .name, .radius, .location], toSection: .details)
            snapshot.appendItems([.delete], toSection: .delete)
            snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().itemIdentifiers.contains($0) && $0 != .name })
        }
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func setUpCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [unowned self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            configuration.backgroundColor = .pageBackground
            let section = dataSource.sectionIdentifier(for: index)
            configuration.footerMode = section == .details ? .supplementary : .none
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .pageBackground
        collectionView.keyboardDismissMode = .interactive
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        let menu = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in configureMenu(cell, item) }
        let map = UICollectionView.CellRegistration<FrequentPlaceMapCell, Item> { [unowned self] cell, _, _ in
            cell.backgroundConfiguration = card()
            if let place { cell.update(place) }
        }
        let name = UICollectionView.CellRegistration<SettingsTextFieldCell, Item> { [unowned self] cell, _, _ in
            nameCell = cell
            cell.backgroundConfiguration = card()
            cell.accessories = [.customView(configuration: .init(customView: nameLabel, placement: .leading()))]
            cell.field.placeholder = place?.kind.title
            cell.field.textAlignment = .right
            cell.field.accessibilityLabel = String(localized: "Name")
            cell.field.accessibilityIdentifier = "frequent-place-name"
            if !cell.field.isFirstResponder { cell.field.text = place?.name }
            cell.onChange = { [weak self] text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                self?.change { $0.name = trimmed.isEmpty ? nil : trimmed }
            }
            cell.onReturn = { [weak cell] in cell?.field.resignFirstResponder() }
        }
        let delete = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, _ in
            var configuration = UIListContentConfiguration.cell()
            configuration.text = String(localized: "Delete Place")
            configuration.textProperties.color = .systemRed
            cell.contentConfiguration = configuration
            cell.backgroundConfiguration = card()
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, item in
            switch item {
            case .kind, .radius: view.dequeueConfiguredReusableCell(using: menu, for: indexPath, item: item)
            case .name: view.dequeueConfiguredReusableCell(using: name, for: indexPath, item: item)
            case .location: view.dequeueConfiguredReusableCell(using: map, for: indexPath, item: item)
            case .delete: view.dequeueConfiguredReusableCell(using: delete, for: indexPath, item: item)
            }
        }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { _, _, _ in }
        dataSource.supplementaryViewProvider = { view, _, indexPath in
            let cell = view.dequeueConfiguredReusableSupplementary(using: footer, for: indexPath)
            var configuration = UIListContentConfiguration.footer()
            configuration.text = String(localized: "Nothing is recorded inside this circle. A larger circle saves more battery near home but may hide short walks nearby.")
            cell.contentConfiguration = configuration
            return cell
        }
    }

    private func configureMenu(_ cell: UICollectionViewListCell, _ item: Item) {
        guard let place else { return }
        let kind = item == .kind
        var configuration = UIListContentConfiguration.valueCell()
        configuration.text = kind ? String(localized: "Type") : String(localized: "Size")
        configuration.secondaryText = kind ? place.kind.title : radiusTitle(place.radius)
        cell.contentConfiguration = configuration
        cell.backgroundConfiguration = card()
        let actions = kind ? FrequentPlace.Kind.allCases.map { value in
            UIAction(title: value.title, state: place.kind == value ? .on : .off) { [weak self] _ in self?.change { $0.kind = value } }
        } : Self.radii.map { value in
            UIAction(title: radiusTitle(value), state: place.radius == value ? .on : .off) { [weak self] _ in self?.change { $0.radius = value } }
        }
        cell.accessories = [.popUpMenu(UIMenu(options: .singleSelection, children: actions))]
        cell.isAccessibilityElement = true
        cell.accessibilityLabel = configuration.text
        cell.accessibilityValue = configuration.secondaryText
        cell.accessibilityTraits = .button
        cell.accessibilityIdentifier = kind ? "place-kind" : "place-radius"
    }

    private func radiusTitle(_ value: Double) -> String {
        Measurement(value: value, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .asProvided))
    }

    private func changeLocation() {
        guard let place else { return }
        view.endEditing(true)
        let coordinate = CLLocationCoordinate2D(latitude: place.center.latitude, longitude: place.center.longitude)
        weak var chooser: PlaceChooserViewController?
        let controller = PlaceChooserViewController(query: "", coordinate: coordinate, region: nil, startRegion: nil, search: { hint in
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = hint.name
            request.resultTypes = [.pointOfInterest, .address]
            if let region = chooser?.visibleRegion { request.region = region }
            let items = try? await MKLocalSearch(request: request).start().mapItems
            return (items ?? []).compactMap(PlaceSearch.makeCandidate)
        }, onSelect: { [weak self] candidate in
            self?.change { $0.center = GeoPoint(latitude: candidate.latitude, longitude: candidate.longitude) }
            self?.dismiss(animated: true)
        }, onCancel: { [weak self] in self?.dismiss(animated: true) }, requiresConfirmation: true)
        chooser = controller
        let navigation = NavigationController(rootViewController: controller)
        navigation.modalPresentationStyle = .pageSheet
        navigation.sheetPresentationController?.detents = [.large()]
        present(navigation, animated: true)
    }

    private func card() -> UIBackgroundConfiguration {
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .cardBackground
        return background
    }

    private func change(_ edit: (inout FrequentPlace) -> Void) {
        guard var place else { return }
        edit(&place)
        place.state = .confirmed
        recorder.savePlace(place)
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath) != .name
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        if dataSource.itemIdentifier(for: indexPath) == .location { return changeLocation() }
        guard dataSource.itemIdentifier(for: indexPath) == .delete else { return }
        let alert = UIAlertController(title: String(localized: "Delete this place?"),
                                      message: String(localized: "Recording resumes inside it. It may be suggested again later."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Delete Place"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            recorder.deletePlace(id: placeId)
            navigationController?.popViewController(animated: true)
        })
        present(alert, animated: true)
    }
}
