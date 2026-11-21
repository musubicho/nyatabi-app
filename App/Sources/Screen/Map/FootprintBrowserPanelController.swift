import UIKit

final class FootprintBrowserPanelController: UIViewController, UICollectionViewDelegate {
    struct Row {
        enum ID: Hashable { case city(String), stay(String), day(String), visit(String), status, countAsVisited, segment(Int), dayKind, empty }
        var id: ID
        var section: String
        var title: String
        var subtitle: String?
        var detail: String?
        var selectable = false
        var symbol: String?
        var button: String?
        var buttonKind = CapsuleKind.tint
        var menu: UIMenu?
    }

    var scope: FootprintBrowserViewController.Scope
    var expandedStay: String?
    var onSelect: (Row.ID) -> Void = { _ in }
    var menu: (Row.ID) -> UIMenu? = { _ in nil }
    var onLayout: () -> Void = {}
    private let heading = UILabel()
    private let subtitle = UILabel()
    private let column = UIStackView()
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<String, Row.ID>!
    private var rows: [Row.ID: Row] = [:]

    init(scope: FootprintBrowserViewController.Scope = .overview) {
        self.scope = scope
        super.init(nibName: nil, bundle: nil)
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        heading.font = .appPreferredFont(forTextStyle: .title2)
        heading.numberOfLines = 2
        subtitle.font = .appPreferredFont(forTextStyle: .footnote)
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 2
        heading.accessibilityIdentifier = "footprint-browser-summary"
        column.addArrangedSubview(heading)
        column.addArrangedSubview(subtitle)
        column.axis = .vertical
        column.spacing = 5
        setUpCollection()
        for child in [column, collectionView] as [UIView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12), column.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 22),
            column.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -22),
            collectionView.topAnchor.constraint(equalTo: column.bottomAnchor, constant: 12),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor), collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        onLayout()
    }

    private func setUpCollection() {
        let layout = UICollectionViewCompositionalLayout { [weak self] section, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
            configuration.backgroundColor = .clear
            let name = self?.dataSource?.sectionIdentifier(for: section) ?? ""
            configuration.headerMode = name.isEmpty ? .none : .supplementary
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.accessibilityIdentifier = "footprint-browser-list"
        let registration = UICollectionView.CellRegistration<UICollectionViewListCell, Row.ID> { [weak self] cell, _, id in self?.configure(cell, id) }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collection, path, id in
            collection.dequeueConfiguredReusableCell(using: registration, for: path, item: id)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, path in
            var content = UIListContentConfiguration.header()
            content.text = self?.dataSource.sectionIdentifier(for: path.section)
            content.textProperties.color = .secondaryLabel
            cell.contentConfiguration = content
            cell.backgroundConfiguration = .clear()
        }
        dataSource.supplementaryViewProvider = { collection, _, path in collection.dequeueConfiguredReusableSupplementary(using: header, for: path) }
    }

    func setAccessory(_ accessory: UIView?) {
        loadViewIfNeeded()
        for view in column.arrangedSubviews.dropFirst(2) where view !== accessory { view.removeFromSuperview() }
        guard let accessory, accessory.superview !== column else { return }
        column.addArrangedSubview(accessory)
        column.setCustomSpacing(Spacing.m, after: subtitle)
    }

    func setSubtitle(_ text: String?) {
        loadViewIfNeeded()
        subtitle.text = text
        subtitle.isHidden = text == nil
    }

    func apply(title: String, subtitle: String?, rows: [Row]) {
        loadViewIfNeeded()
        heading.text = title
        self.subtitle.text = subtitle
        self.subtitle.isHidden = subtitle == nil
        self.rows = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var snapshot = NSDiffableDataSourceSnapshot<String, Row.ID>()
        for row in rows {
            if !snapshot.sectionIdentifiers.contains(row.section) { snapshot.appendSections([row.section]) }
            snapshot.appendItems([row.id], toSection: row.section)
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().itemIdentifiers.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func configure(_ cell: UICollectionViewListCell, _ id: Row.ID) {
        guard let row = rows[id] else { return }
        var content = UIListContentConfiguration.subtitleCell()
        content.text = row.title
        content.secondaryText = row.subtitle
        content.textProperties.font = .appPreferredFont(forTextStyle: .body)
        content.secondaryTextProperties.font = .appPreferredFont(forTextStyle: .footnote)
        content.secondaryTextProperties.color = .secondaryLabel
        content.image = row.symbol.flatMap { MusubiIcon.uiImage(for: $0) }
        content.imageProperties.maximumSize = CGSize(width: 26, height: 26)
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 11, leading: 22, bottom: 11, trailing: 22)
        cell.contentConfiguration = content
        cell.backgroundConfiguration = .clear()
        cell.accessories = row.selectable ? [.disclosureIndicator()] : []
        if let title = row.button {
            let button = UIButton.capsule(row.buttonKind)
            button.configuration?.title = title
            if let menu = row.menu {
                button.menu = menu
                button.showsMenuAsPrimaryAction = true
                button.configuration?.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
                button.configuration?.imagePlacement = .trailing
                button.configuration?.imagePadding = Spacing.xs
            } else {
                button.addAction(UIAction { [weak self] _ in self?.onSelect(id) }, for: .primaryActionTriggered)
            }
            button.accessibilityIdentifier = "\(identifier(id))-type"
            cell.accessories = [.customView(configuration: .init(customView: button, placement: .trailing()))]
        }
        if let detail = row.detail {
            let label = UILabel()
            label.text = detail
            label.font = .appPreferredFont(forTextStyle: .footnote)
            label.textColor = .secondaryLabel
            cell.accessories.insert(.customView(configuration: .init(customView: label, placement: .trailing())), at: 0)
        }
        cell.accessibilityIdentifier = identifier(id)
    }

    private func identifier(_ id: Row.ID) -> String {
        switch id {
        case .city(let key): "footprint-city-\(key)"
        case .day(let date): "footprint-day-\(date)"
        case .stay(let key): "footprint-stay-\(key)"
        case .countAsVisited: "footprint-count-as-visited"
        case .segment(let index): "footprint-segment-\(index)"
        case .dayKind: "footprint-day-kind"
        default: "footprint-row-\(id)"
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath).flatMap { rows[$0]?.selectable } ?? false
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        if let id = dataSource.itemIdentifier(for: indexPath) { onSelect(id) }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let id = indexPaths.first.flatMap(dataSource.itemIdentifier(for:)), let menu = menu(id) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in menu })
    }

}
