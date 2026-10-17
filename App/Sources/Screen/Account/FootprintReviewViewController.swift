import LedgerDomain
import SwiftUI
import UIKit

final class FootprintReviewViewController: UIViewController, UICollectionViewDelegate {
    enum Section: Hashable { case summary, rules, days, homes, corrections }
    enum Item: Hashable { case summary, checking, change(Int), moreChanges, apply, day(String), noDays, home(EntityID), addHome, correction(UUID) }

    private let model = FootprintReview()
    private let sorting = FootprintSorting.shared
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var showsAllChanges = false
    private var loadedRevision: Int?

    init() {
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Daily & Trip Days")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        setUpCollectionView()
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: nil)
        more.accessibilityLabel = String(localized: "More")
        more.accessibilityIdentifier = "footprint-review-more"
        navigationItem.rightBarButtonItem = more
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        for path in collectionView.indexPathsForSelectedItems ?? [] { collectionView.deselectItem(at: path, animated: animated) }
    }

    override func updateProperties() {
        super.updateProperties()
        let revision = sorting.revision + FootprintRecorder.shared.revision
        if loadedRevision != revision {
            loadedRevision = revision
            model.load()
        }
        if sorting.outdatedRules { model.previewRules() }
        if let rules = model.rules, rules.changes.isEmpty, !model.applying { model.applyRules() }
        if let error = model.error, presentedViewController == nil {
            model.error = nil
            let alert = UIAlertController(title: String(localized: "Couldn't update your days"), message: error, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
        }
        navigationItem.rightBarButtonItem?.menu = menu
        reload()
    }

    private var menu: UIMenu {
        let spans = FootprintReview.Span.allCases.map { span in
            UIAction(title: span == .year ? String(localized: "This Year") : String(localized: "All History"), state: model.span == span ? .on : .off) { [weak self] _ in
                self?.model.span = span
                self?.model.load()
            }
        }
        let all = UIAction(title: String(localized: "Show All Days"), musubi: "calendar", attributes: []) { [weak self] _ in
            guard let self else { return }
            model.showsAllDays.toggle()
        }
        all.state = model.showsAllDays ? .on : .off
        let again = UIAction(title: String(localized: "Sort All History Again"), musubi: "arrow.clockwise") { _ in
            FootprintSorting.shared.resort(DateInterval(start: .distantPast, end: .distantFuture))
        }
        return UIMenu(children: [UIMenu(options: .displayInline, children: spans), all, again])
    }

    private func setUpCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [unowned self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            configuration.backgroundColor = .pageBackground
            let section = dataSource.sectionIdentifier(for: index)
            configuration.headerMode = section.flatMap(header) == nil ? .none : .supplementary
            if section == .corrections { configuration.trailingSwipeActionsConfigurationProvider = { [unowned self] path in swipe(path) } }
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .pageBackground
        collectionView.accessibilityIdentifier = "footprint-review"
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor), collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor), collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in configure(cell, item) }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, path, item in
            view.dequeueConfiguredReusableCell(using: cell, for: path, item: item)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [unowned self] cell, _, path in
            var content = UIListContentConfiguration.header()
            content.text = dataSource.sectionIdentifier(for: path.section).flatMap(header)
            cell.contentConfiguration = content
        }
        dataSource.supplementaryViewProvider = { view, _, path in view.dequeueConfiguredReusableSupplementary(using: header, for: path) }
    }

    private func header(_ section: Section) -> String? {
        switch section {
        case .days:
            model.showsAllDays ? String(localized: "All days · \(model.days.count)") : String(localized: "Needs a look · \(model.needsALook.count)")
        case .homes: String(localized: "Homes")
        case .corrections: String(localized: "Your corrections · \(model.corrections.count)")
        case .summary, .rules: nil
        }
    }

    private var shownDays: [FootprintDay] { model.showsAllDays ? model.days : model.needsALook }

    private func reload() {
        guard let dataSource else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.summary])
        snapshot.appendItems([.summary])
        if sorting.outdatedRules {
            if let rules = model.rules, !rules.changes.isEmpty {
                snapshot.appendSections([.rules])
                let shown = showsAllChanges ? rules.changes.count : min(2, rules.changes.count)
                snapshot.appendItems((0..<shown).map(Item.change) + (shown < rules.changes.count ? [.moreChanges] : []) + [.apply])
            } else if model.previewing {
                snapshot.appendSections([.rules])
                snapshot.appendItems([.checking])
            }
        }
        snapshot.appendSections([.days])
        let days = shownDays
        snapshot.appendItems(days.isEmpty ? [.noDays] : days.map { .day($0.date) })
        snapshot.appendSections([.homes])
        snapshot.appendItems(model.homes.map { .home($0.id) } + [.addHome])
        if !model.corrections.isEmpty {
            snapshot.appendSections([.corrections])
            snapshot.appendItems(model.corrections.map { .correction($0.id) })
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().itemIdentifiers.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
        for path in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
            guard let cell = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: path) as? UICollectionViewListCell,
                  var content = cell.contentConfiguration as? UIListContentConfiguration else { continue }
            content.text = dataSource.sectionIdentifier(for: path.section).flatMap(header)
            cell.contentConfiguration = content
        }
    }

    private func configure(_ cell: UICollectionViewListCell, _ item: Item) {
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .cardBackground
        cell.backgroundConfiguration = background
        cell.accessories = []
        cell.accessibilityIdentifier = nil
        switch item {
        case .summary:
            let counts = [FootprintScene.everyday, .trip, .uncertain].map { (scene: $0, count: model.count($0)) }
            let span = model.span == .year ? String(localized: "This year") : String(localized: "All history")
            let note = sorting.isRunning ? String(localized: "Sorting new footprints…") : String(localized: "\(span) · sorted automatically")
            cell.contentConfiguration = UIHostingConfiguration { FootprintReviewSummary(counts: counts, note: note) }
        case .checking:
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Checking what the updated rules change…"), symbol: "arrow.clockwise", color: .secondary) { ProgressView() }
            }
        case .change(let index):
            guard let changes = model.rules?.changes, changes.indices.contains(index) else { return }
            let change = changes[index]
            let title = [FootprintFormat.days(change.dates), model.name(at: change.center)].compactMap(\.self).joined(separator: " · ")
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(title, subtitle: change.from.dayTitle + " → " + change.to.dayTitle, symbol: change.to.symbol, color: change.to.tint)
            }
        case .moreChanges:
            var content = cell.defaultContentConfiguration()
            content.text = String(localized: "Show \((model.rules?.changes.count ?? 0) - 2) More")
            content.textProperties.color = .tintColor
            cell.contentConfiguration = content
        case .apply:
            cell.contentConfiguration = UIHostingConfiguration {
                FootprintRulesApply(days: model.rules?.days ?? 0, applying: model.applying) { [weak self] in self?.model.applyRules() }
            }
            cell.accessibilityIdentifier = "footprint-review-apply"
        case .day(let date):
            guard let day = model.days.first(where: { $0.date == date }) else { return }
            let title = [FootprintFormat.day(date), model.name(at: day.center)].compactMap(\.self).joined(separator: " · ")
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(title, subtitle: FootprintFormat.dayDetail(day), symbol: day.kind.symbol, color: day.kind.tint, chevron: true)
            }
            cell.accessibilityIdentifier = "footprint-review-day-\(date)"
        case .noDays:
            var content = cell.defaultContentConfiguration()
            content.text = model.loaded ? String(localized: "Every day is sorted.") : String(localized: "Loading…")
            content.textProperties.color = .secondaryLabel
            cell.contentConfiguration = content
        case .home(let id):
            guard let home = model.homes.first(where: { $0.id == id }) else { return }
            let current = home.isHome(at: .now)
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(home.name ?? model.name(at: home.center) ?? FrequentPlace.Kind.home.title, subtitle: FootprintFormat.periods(home.periods),
                        symbol: "house", color: current ? .accentColor : .secondary, chevron: true)
            }
        case .addHome:
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Add a Home"), symbol: "plus", color: .accentColor, titleColor: .accentColor)
            }
            cell.accessibilityIdentifier = "footprint-review-add-home"
        case .correction(let id):
            guard let correction = model.corrections.first(where: { $0.id == id }) else { return }
            let title = [FootprintFormat.span(correction.range), correction.center.flatMap(model.name)].compactMap(\.self).joined(separator: " · ")
            let scope = correction.center == nil ? String(localized: "all places") : String(localized: "this place")
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(title, subtitle: correction.presetTitle + " · " + scope, symbol: correction.scene?.symbol ?? "pencil", color: correction.scene?.tint ?? .secondary)
            }
        }
    }

    private func swipe(_ path: IndexPath) -> UISwipeActionsConfiguration? {
        guard case .correction(let id) = dataSource.itemIdentifier(for: path), let correction = model.corrections.first(where: { $0.id == id }) else { return nil }
        let remove = UIContextualAction(style: .destructive, title: String(localized: "Remove")) { [weak self] _, _, done in
            self?.model.removeCorrection(correction)
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [remove])
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .day, .home, .addHome, .moreChanges, .correction: true
        default: false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .day(let date):
            navigationController?.pushViewController(FootprintBrowserViewController.day(date), animated: true)
        case .moreChanges:
            showsAllChanges = true
            reload()
        case .home(let id):
            guard let home = model.homes.first(where: { $0.id == id }) else { return }
            navigationController?.pushViewController(HomePeriodViewController(home: home), animated: true)
        case .addHome:
            navigationController?.pushViewController(AddHomeViewController(), animated: true)
        case .correction(let id):
            guard let correction = model.corrections.first(where: { $0.id == id }) else { return }
            navigationController?.pushViewController(FootprintBrowserViewController.day(LocalClock.string(max(correction.range.start, .distantPast), in: .current)), animated: true)
        default: break
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let path = indexPaths.first, case .correction(let id) = dataSource.itemIdentifier(for: path),
              let correction = model.corrections.first(where: { $0.id == id }) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            UIMenu(children: [UIAction(title: String(localized: "Remove Correction"), musubi: "trash", attributes: .destructive) { _ in self?.model.removeCorrection(correction) }])
        })
    }
}

private struct FootprintReviewSummary: View {
    var counts: [(scene: FootprintScene, count: Int)]
    var note: String

    var body: some View {
        VStack(spacing: Spacing.s) {
            Grid(horizontalSpacing: Spacing.s) {
                GridRow {
                    ForEach(counts, id: \.scene) { item in
                        VStack(spacing: 2) {
                            Text(item.count, format: .number)
                                .font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(item.scene == .trip ? Color.accentColor : .primary)
                            Text(item.scene.dayTitle).font(.footnote).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            Text(note).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, Spacing.s)
        .accessibilityElement(children: .combine)
    }
}

private struct FootprintRulesApply: View {
    var days: Int
    var applying: Bool
    var onApply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Updated rules change \(days) days").font(.body.weight(.semibold))
                Text("Nothing changes until you apply.").font(.subheadline).foregroundStyle(.secondary)
            }
            Button(action: onApply) {
                Text("Apply \(days) Changes").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(applying)
        }
        .padding(.vertical, Spacing.xs)
    }
}
