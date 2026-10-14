import LedgerDomain
import UIKit

final class PlaceDetailViewController: UIViewController, UICollectionViewDelegate {
    enum Section: Hashable { case kind, name, radius, delete }
    enum Item: Hashable { case kind, name, radius, delete }

    private static let radii: [Double] = [100, 150, 250]

    private let placeId: EntityID
    private let recorder = FootprintRecorder.shared
    private var place: FrequentPlace?
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let kindChips = ChoiceChips(titles: FrequentPlace.Kind.allCases.map(\.title), identifier: "place-kind")
    private let radiusChips = ChoiceChips(titles: PlaceDetailViewController.radii.map {
        Measurement(value: $0, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .asProvided))
    }, identifier: "place-radius")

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
        kindChips.onSelect = { [weak self] index in self?.change { $0.kind = FrequentPlace.Kind.allCases[index] } }
        radiusChips.onSelect = { [weak self] index in self?.change { $0.radius = Self.radii[index] } }
        setUpCollectionView()
    }

    override func updateProperties() {
        super.updateProperties()
        place = recorder.places.first { $0.id == placeId }
        title = place?.title
        guard let dataSource else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if place != nil {
            snapshot.appendSections([.kind, .name, .radius, .delete])
            for (section, item) in [(Section.kind, Item.kind), (.name, .name), (.radius, .radius), (.delete, .delete)] { snapshot.appendItems([item], toSection: section) }
            snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().itemIdentifiers.contains($0) && $0 != .name })
        }
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func setUpCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [unowned self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            configuration.backgroundColor = .pageBackground
            let section = dataSource.sectionIdentifier(for: index)
            configuration.headerMode = section.flatMap(header) == nil ? .none : .supplementary
            configuration.footerMode = section == .radius ? .supplementary : .none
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
        let chips = UICollectionView.CellRegistration<HostedViewCell, Item> { [unowned self] cell, _, item in
            guard let place else { return }
            cell.backgroundConfiguration = card()
            if item == .kind {
                kindChips.update(selected: FrequentPlace.Kind.allCases.firstIndex(of: place.kind) ?? 0, enabled: true)
                cell.host(kindChips, .leading(inset: 0))
            } else {
                radiusChips.update(selected: Self.radii.firstIndex(of: place.radius) ?? -1, enabled: true)
                cell.host(radiusChips, .leading(inset: 0))
            }
            cell.contentView.directionalLayoutMargins.top = Spacing.m
        }
        let name = UICollectionView.CellRegistration<SettingsTextFieldCell, Item> { [unowned self] cell, _, _ in
            cell.backgroundConfiguration = card()
            cell.field.placeholder = place?.kind.title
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
            case .kind, .radius: view.dequeueConfiguredReusableCell(using: chips, for: indexPath, item: item)
            case .name: view.dequeueConfiguredReusableCell(using: name, for: indexPath, item: item)
            case .delete: view.dequeueConfiguredReusableCell(using: delete, for: indexPath, item: item)
            }
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { _, _, _ in }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { _, _, _ in }
        dataSource.supplementaryViewProvider = { [unowned self] view, kind, indexPath in
            let isHeader = kind == UICollectionView.elementKindSectionHeader
            let cell = view.dequeueConfiguredReusableSupplementary(using: isHeader ? header : footer, for: indexPath)
            var configuration: UIListContentConfiguration = isHeader ? .header() : .footer()
            configuration.text = isHeader ? dataSource.sectionIdentifier(for: indexPath.section).flatMap(self.header)
                : String(localized: "Nothing is recorded inside this circle. A larger circle saves more battery near home but may hide short walks nearby.")
            cell.contentConfiguration = configuration
            return cell
        }
    }

    private func header(_ section: Section) -> String? {
        switch section {
        case .kind: String(localized: "Type")
        case .name: String(localized: "Name")
        case .radius: String(localized: "Size")
        case .delete: nil
        }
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
        dataSource.itemIdentifier(for: indexPath) == .delete
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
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
