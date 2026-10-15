import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

final class PlaceChooserPanelController: UIViewController {
    enum Section: Hashable { case title(String), trip, recent, results, status }
    enum Item: Hashable { case title(String), trip(Int), recent(Int), result(Int), searching, empty }

    let searchField: UISearchTextField = PlaceSearchField()
    var onPick: (Candidate) -> Void = { _ in }
    var onPinMode: () -> Void = {}
    var onCompactHeight: (CGFloat) -> Void = { _ in }
    var scrollView: UIScrollView { collectionView }
    var glass = true {
        didSet {
            guard glass != oldValue, isViewLoaded else { return }
            applyGlass()
        }
    }

    private let model: PlaceChooserModel
    private let searchBox = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let countLabel = UILabel()
    private let pinButton = UIButton.capsule(.tint)
    private let headerRow = UIStackView()
    private let bottomStack = UIStackView()
    private let pinCard: UIHostingController<PlaceChooserPinCard>
    private let tray: UIHostingController<PlaceChooserTray>
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var compactHeight: CGFloat = 0

    init(model: PlaceChooserModel, onNearby: @escaping (Candidate) -> Void, onUse: @escaping () -> Void,
         onRemove: @escaping (Int) -> Void, onDone: @escaping () -> Void) {
        self.model = model
        pinCard = UIHostingController(rootView: PlaceChooserPinCard(model: model, onNearby: onNearby, onUse: onUse))
        tray = UIHostingController(rootView: PlaceChooserTray(model: model, onRemove: onRemove, onDone: onDone))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()

        searchField.placeholder = String(localized: "Store, address, or city")
        searchField.returnKeyType = .search
        searchField.backgroundColor = .clear
        searchField.borderStyle = .none
        searchField.clearButtonMode = .always
        searchField.rightView = spinner
        searchField.accessibilityLabel = String(localized: "Place search keywords")
        searchField.accessibilityIdentifier = "place-search"
        searchBox.layer.cornerRadius = 22
        searchBox.layer.cornerCurve = .continuous
        searchBox.addSubview(searchField)

        countLabel.font = .appPreferredFont(forTextStyle: .footnote)
        countLabel.textColor = .secondaryLabel
        countLabel.adjustsFontForContentSizeCategory = true
        pinButton.configuration?.title = String(localized: "Pin on Map")
        pinButton.configuration?.image = MusubiIcon.glyph(for: "mappin.and.ellipse", side: 15)
        pinButton.configuration?.imagePadding = Spacing.xs
        pinButton.accessibilityIdentifier = "place-pin-mode"
        pinButton.addAction(UIAction { [weak self] _ in self?.onPinMode() }, for: .primaryActionTriggered)
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.addArrangedSubview(countLabel)
        headerRow.addArrangedSubview(UIView())
        headerRow.addArrangedSubview(pinButton)

        configureCollectionView()

        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            self?.configure(cell, item)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: item)
        }

        for host in [pinCard, tray] as [UIViewController] {
            addChild(host)
            host.view.backgroundColor = .clear
        }
        pinCard.sizingOptions = .intrinsicContentSize
        tray.sizingOptions = .intrinsicContentSize
        bottomStack.axis = .vertical
        bottomStack.addArrangedSubview(tray.view)

        for subview in [searchBox, headerRow, collectionView, pinCard.view, bottomStack] as [UIView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        pinCard.didMove(toParent: self)
        tray.didMove(toParent: self)
        searchField.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            searchBox.topAnchor.constraint(equalTo: view.topAnchor, constant: Spacing.xl),
            searchBox.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Spacing.l),
            searchBox.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Spacing.l),
            searchBox.heightAnchor.constraint(equalToConstant: 44),
            searchField.leadingAnchor.constraint(equalTo: searchBox.leadingAnchor, constant: Spacing.xs),
            searchField.trailingAnchor.constraint(equalTo: searchBox.trailingAnchor, constant: -Spacing.xs),
            searchField.centerYAnchor.constraint(equalTo: searchBox.centerYAnchor),
            headerRow.topAnchor.constraint(equalTo: searchBox.bottomAnchor, constant: Spacing.m),
            headerRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Spacing.l + Spacing.xs),
            headerRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Spacing.l),
            collectionView.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: Spacing.xs),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomStack.topAnchor),
            pinCard.view.topAnchor.constraint(equalTo: searchBox.bottomAnchor, constant: Spacing.l),
            pinCard.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pinCard.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomStack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomStack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomStack.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Spacing.s),
        ])
        applyGlass()
    }

    private func configureCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self, let section = dataSource.sectionIdentifier(for: index) else { return nil }
            let bare = if case .title = section { true } else { section == .status }
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.backgroundColor = .clear
            config.showsSeparators = !bare
            config.separatorConfiguration.color = .separator
            config.itemSeparatorHandler = { [weak self] indexPath, separator in
                var separator = separator
                let count = self?.dataSource.snapshot().numberOfItems(inSection: section) ?? 0
                if indexPath.item == count - 1 { separator.bottomSeparatorVisibility = .hidden }
                return separator
            }
            let layoutSection = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            let card = NSDirectionalEdgeInsets(top: Spacing.xs, leading: Spacing.l, bottom: Spacing.m, trailing: Spacing.l)
            layoutSection.contentInsets = bare ? NSDirectionalEdgeInsets(top: Spacing.xs, leading: Spacing.l, bottom: 0, trailing: Spacing.l) : card
            if !glass, !bare {
                let background = NSCollectionLayoutDecorationItem.background(elementKind: JourneyCardBackground.kind)
                background.contentInsets = card
                layoutSection.decorationItems = [background]
            }
            return layoutSection
        }
        layout.register(JourneyCardBackground.self, forDecorationViewOfKind: JourneyCardBackground.kind)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .interactive
        collectionView.delegate = self
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let tray = bottomStack.frame.height + Spacing.s
        let content = model.mode == .pin ? pinCard.view.frame.maxY + Spacing.m : headerRow.frame.maxY + Spacing.m
        let height = (content + tray + view.safeAreaInsets.bottom).rounded(.up)
        if height > 0, abs(height - compactHeight) > 0.5 {
            compactHeight = height
            onCompactHeight(height)
        }
    }

    override func updateProperties() {
        super.updateProperties()
        guard isViewLoaded else { return }
        let pin = model.mode == .pin
        pinCard.view.isHidden = !pin
        headerRow.isHidden = pin
        collectionView.isHidden = pin
        tray.view.isHidden = !model.multi || model.selected.isEmpty
        searchField.rightViewMode = model.loading ? .always : .never
        if model.loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        countLabel.text = model.mode == .results ? String(localized: "\(model.results.count) results") : nil

        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        switch model.mode {
        case .pin: break
        case .suggestions:
            if !model.trip.isEmpty {
                snapshot.appendSections([.title(model.tripTitle)])
                snapshot.appendItems([.title(model.tripTitle)])
                snapshot.appendSections([.trip])
                snapshot.appendItems(model.trip.indices.map(Item.trip), toSection: .trip)
            }
            if !model.recent.isEmpty {
                let recent = String(localized: "Recent")
                snapshot.appendSections([.title(recent)])
                snapshot.appendItems([.title(recent)])
                snapshot.appendSections([.recent])
                snapshot.appendItems(model.recent.indices.map(Item.recent), toSection: .recent)
            }
        case .searching:
            snapshot.appendSections([.status])
            snapshot.appendItems([.searching], toSection: .status)
        case .empty:
            snapshot.appendSections([.status])
            snapshot.appendItems([.empty], toSection: .status)
        case .results:
            snapshot.appendSections([.results])
            snapshot.appendItems(model.results.indices.map(Item.result), toSection: .results)
        }
        _ = model.selected
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
        view.setNeedsLayout()
    }

    private func applyGlass() {
        view.backgroundColor = glass ? .clear : .pageBackground
        searchBox.backgroundColor = glass ? UIColor.iconInk.withAlphaComponent(0.08) : .cardBackground
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private func candidate(for item: Item) -> Candidate? {
        switch item {
        case .trip(let index): model.trip.indices.contains(index) ? Candidate(model.trip[index].place) : nil
        case .recent(let index): model.recent.indices.contains(index) ? Candidate(model.recent[index]) : nil
        case .result(let index): model.results.indices.contains(index) ? model.results[index] : nil
        case .title, .searching, .empty: nil
        }
    }

    private func configure(_ cell: UICollectionViewListCell, _ item: Item) {
        cell.backgroundConfiguration = .clear()
        let checked = candidate(for: item).map { model.multi ? model.isSelected($0) : nil } ?? nil
        let row: PlaceListRow? = switch item {
        case .trip(let index): model.trip.indices.contains(index) ? Self.row(model.trip[index], checked: checked) : nil
        case .recent(let index):
            model.recent.indices.contains(index)
                ? PlaceListRow(leading: .tile(symbol: "clock", color: .secondary), title: model.recent[index].name,
                               subtitle: model.recent[index].address, checked: checked)
                : nil
        case .result(let index):
            model.results.indices.contains(index)
                ? PlaceListRow(leading: .number(index + 1), title: model.results[index].name, subtitle: model.results[index].address,
                               osm: model.results[index].provider == "osm", checked: checked)
                : nil
        case .title, .searching, .empty: nil
        }
        cell.accessibilityIdentifier = switch item {
        case .title: nil
        case .trip(let index): "place-trip-\(index)"
        case .recent(let index): "place-recent-\(index)"
        case .result(let index): "place-result-\(index)"
        case .searching: "place-searching"
        case .empty: "place-empty"
        }
        if case .title(let text) = item {
            cell.contentConfiguration = UIHostingConfiguration {
                Text(text).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }.margins(.vertical, Spacing.xs).margins(.horizontal, Spacing.xs).minSize(height: 0)
        } else if let row {
            cell.contentConfiguration = UIHostingConfiguration { row }.margins(.horizontal, Spacing.m).margins(.vertical, Spacing.s)
        } else if item == .searching {
            cell.contentConfiguration = UIHostingConfiguration { ProgressView("Searching…").frame(maxWidth: .infinity) }.margins(.vertical, Spacing.xl)
        } else {
            cell.contentConfiguration = UIHostingConfiguration {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("No places found").font(.headline)
                    Text("Try other keywords, or pin a spot on the map").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }.margins(.horizontal, Spacing.xs).margins(.vertical, Spacing.m)
        }
    }

    private static func row(_ suggestion: PlaceSuggestion, checked: Bool?) -> PlaceListRow {
        let category = suggestion.category ?? suggestion.planKind.flatMap(category(for:))
        let label = suggestion.category.map(CategoryPresets.displayName(for:)) ?? suggestion.planKind.map(PlanStyle.label(for:))
        let day = suggestion.day.flatMap(LocalClock.day).flatMap(Calendar.current.date(from:))?.formatted(.dateTime.month(.abbreviated).day())
        let symbol = suggestion.category == nil ? suggestion.planKind.map(PlanStyle.symbol(for:)) ?? CategoryStyle.symbol(for: nil) : CategoryStyle.symbol(for: category)
        return PlaceListRow(leading: .tile(symbol: symbol, color: Color(uiColor: CategoryStyle.color(for: category))), title: suggestion.place.name,
                            subtitle: [label, day].compactMap { $0 }.joined(separator: " · "), checked: checked)
    }

    private static func category(for kind: PlanKind) -> String? {
        switch kind {
        case .lodging: "lodging"
        case .meal: "food"
        case .flight: "flights"
        case .train, .bus: "transit"
        case .sight: "tickets"
        case .other: nil
        }
    }
}

extension PlaceChooserPanelController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath).flatMap(candidate(for:)) != nil
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath), let place = candidate(for: item) else { return }
        onPick(place)
    }
}

private final class PlaceSearchField: UISearchTextField {
    private let inset = Spacing.s

    override func leftViewRect(forBounds bounds: CGRect) -> CGRect {
        var rect = super.leftViewRect(forBounds: bounds)
        rect.origin.x = inset
        return rect
    }

    override func clearButtonRect(forBounds bounds: CGRect) -> CGRect {
        var rect = super.clearButtonRect(forBounds: bounds)
        rect.origin.x = bounds.maxX - inset - rect.width
        return rect
    }

    override func rightViewRect(forBounds bounds: CGRect) -> CGRect {
        var rect = super.rightViewRect(forBounds: bounds)
        rect.origin.x = clearButtonRect(forBounds: bounds).minX - Spacing.xs - rect.width
        return rect
    }

    override func textRect(forBounds bounds: CGRect) -> CGRect { adjusted(super.textRect(forBounds: bounds), in: bounds) }
    override func editingRect(forBounds bounds: CGRect) -> CGRect { adjusted(super.editingRect(forBounds: bounds), in: bounds) }
    override func placeholderRect(forBounds bounds: CGRect) -> CGRect { adjusted(super.placeholderRect(forBounds: bounds), in: bounds) }

    private func adjusted(_ rect: CGRect, in bounds: CGRect) -> CGRect {
        let leading = leftViewRect(forBounds: bounds).maxX + Spacing.s
        return CGRect(x: leading, y: rect.minY, width: max(0, rect.maxX - leading), height: rect.height)
    }
}
