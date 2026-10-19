import LedgerDomain
import SwiftUI
import UIKit

final class FootprintInsightsViewController: UIViewController, UICollectionViewDelegate {
    enum Section: Hashable { case stats, calendar, time, firsts, edges }
    enum Edge: Hashable { case north, south, farthest, longest }
    enum Item: Hashable { case stats, year(Int), calendar(Int), time, placeTypes, country(String), first(String), allFirsts, edge(Edge) }

    let recorder = FootprintRecorder.shared
    private let year = InsightsYear.of(.now)
    private var years = [InsightsYear.of(.now)]
    private var rangeTitles: [String] { [String(localized: "All Time")] + years.map(String.init) }
    private let rangeScroll = UIScrollView()
    private let rangeStack = UIStackView()
    var range = 0
    private var since: Date?
    var selectedYear: Int? { range == 0 ? nil : years.indices.contains(range - 1) ? years[range - 1] : year }
    var insights = FootprintInsights()
    var cities: [LifetimeCity] = []
    private var gate = LifetimeReloadGate()
    private var retry: Task<Void, Never>?
    private var loadToken = 0
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!

    init() {
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Insights")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        setUpCollectionView()
        setUpRangeBar()
        let share = UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), primaryAction: UIAction { [weak self] _ in self?.shareCard() })
        share.accessibilityLabel = String(localized: "Share Footprint")
        share.accessibilityIdentifier = "insights-share"
        navigationItem.rightBarButtonItem = share
        Task { [weak self, recorder] in
            let storage = await recorder.storage()
            guard let self, let first = storage.stats.first else { return }
            since = first
            let start = InsightsYear.of(first)
            years = Array(min(start, year)...year).reversed()
            updateRangeBar()
            reload()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let top = rangeScroll.frame.height
        guard collectionView.contentInset.top != top else { return }
        collectionView.contentInset.top = top
        collectionView.verticalScrollIndicatorInsets.top = top
    }

    private func setUpRangeBar() {
        rangeScroll.showsHorizontalScrollIndicator = false
        rangeScroll.translatesAutoresizingMaskIntoConstraints = false
        rangeStack.axis = .horizontal
        rangeStack.spacing = Spacing.s
        rangeStack.translatesAutoresizingMaskIntoConstraints = false
        rangeScroll.addSubview(rangeStack)
        view.addSubview(rangeScroll)
        let edge = UIScrollEdgeElementContainerInteraction()
        edge.scrollView = collectionView
        edge.edge = .top
        rangeScroll.addInteraction(edge)
        NSLayoutConstraint.activate([
            rangeScroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            rangeScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            rangeScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            rangeScroll.heightAnchor.constraint(equalTo: rangeStack.heightAnchor, constant: Spacing.l),
            rangeStack.topAnchor.constraint(equalTo: rangeScroll.contentLayoutGuide.topAnchor, constant: Spacing.s),
            rangeStack.leadingAnchor.constraint(equalTo: rangeScroll.contentLayoutGuide.leadingAnchor, constant: Spacing.l),
            rangeStack.trailingAnchor.constraint(equalTo: rangeScroll.contentLayoutGuide.trailingAnchor, constant: -Spacing.l),
            rangeStack.bottomAnchor.constraint(equalTo: rangeScroll.contentLayoutGuide.bottomAnchor, constant: -Spacing.s),
        ])
    }

    private func updateRangeBar() {
        rangeStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, title) in rangeTitles.enumerated() {
            rangeStack.addArrangedSubview(rangeButton(index, title: title))
        }
    }

    private func rangeButton(_ index: Int, title: String) -> UIButton {
        let selected = index == range
        var configuration: UIButton.Configuration = .rangeChip(selected: selected)
        configuration.title = title
        let button = UIButton(configuration: configuration)
        if selected { button.tintColor = .accent }
        button.accessibilityTraits = selected ? [.button, .selected] : .button
        button.accessibilityIdentifier = "insights-range-\(index)"
        button.addAction(UIAction { [weak self] _ in
            self?.range = index
            self?.setNeedsUpdateProperties()
        }, for: .primaryActionTriggered)
        return button
    }

    override func updateProperties() {
        super.updateProperties()
        updateRangeBar()
        switch gate.decide(revision: recorder.revision + FootprintRecognition.shared.revision, range: range, now: Date()) {
        case .load: break
        case .wait(let seconds):
            retry?.cancel()
            retry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                self?.setNeedsUpdateProperties()
            }
            return
        case .none: return
        }
        loadToken += 1
        let token = loadToken, interval = interval(for: range)
        Task { [weak self, recorder] in
            let (insights, cities) = await recorder.insights(within: interval, timeZone: .current)
            guard let self, loadToken == token else { return }
            self.insights = insights
            self.cities = cities
            reload()
        }
    }

    private func shareCard() {
        let title = String(localized: "Footprint · \(rangeTitles[range])")
        FootprintShareViewController.present(.range(interval(for: range), title: title), from: self)
    }

    func interval(for range: Int) -> DateInterval {
        guard range > 0, let interval = InsightsYear.interval(years.indices.contains(range - 1) ? years[range - 1] : year)
        else { return DateInterval(start: .distantPast, end: .distantFuture) }
        return interval
    }

    private func setUpCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [unowned self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            configuration.backgroundColor = .pageBackground
            let section = dataSource.sectionIdentifier(for: index)
            configuration.headerMode = section.flatMap(header) == nil ? .none : .supplementary
            let layout = NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
            if section == .stats { layout.contentInsets.top = 0 }
            return layout
        }
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .pageBackground
        collectionView.delegate = self
        view.addSubview(collectionView)
        let plain = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in configure(cell, item) }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, item in
            view.dequeueConfiguredReusableCell(using: plain, for: indexPath, item: item)
        }
        let caption = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { _, _, _ in }
        dataSource.supplementaryViewProvider = { [unowned self] view, _, indexPath in
            let cell = view.dequeueConfiguredReusableSupplementary(using: caption, for: indexPath)
            var configuration = UIListContentConfiguration.header()
            configuration.text = dataSource.sectionIdentifier(for: indexPath.section).flatMap(header)
            cell.contentConfiguration = configuration
            return cell
        }
        reload()
    }

    private func reload() {
        guard let dataSource else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.stats, .calendar, .time])
        snapshot.appendItems([.stats], toSection: .stats)
        snapshot.appendItems(selectedYear.map { [.calendar($0)] } ?? years.map(Item.year), toSection: .calendar)
        snapshot.appendItems(insights.roleTime.values.contains { $0 > 0 } ? [.time, .placeTypes] : [.time], toSection: .time)
        if !insights.firsts.isEmpty {
            snapshot.appendSections([.firsts])
            let rows: [Item] = selectedYear == nil
                ? insights.firsts.countries.map { .country($0.countryCode) }
                : insights.firsts.prefix(5).map { .first(Self.key($0)) }
            let more = selectedYear == nil || insights.firsts.count > 5
            snapshot.appendItems(rows + (more ? [.allFirsts] : []), toSection: .firsts)
        }
        let edges: [Edge] = [insights.northernmost.map { _ in .north }, insights.southernmost.map { _ in .south },
                             insights.farthest.map { _ in .farthest }, insights.longestDay.map { _ in .longest }].compactMap(\.self)
        if !edges.isEmpty {
            snapshot.appendSections([.edges])
            snapshot.appendItems(edges.map(Item.edge), toSection: .edges)
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().itemIdentifiers.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    static func key(_ city: LifetimeCity) -> String { "\(city.countryCode)/\(city.city)" }

    private func header(_ section: Section) -> String? {
        switch section {
        case .calendar: String(localized: "Days on the Map")
        case .time: String(localized: "Where Your Time Went")
        case .firsts: String(localized: "Firsts")
        case .edges: String(localized: "Edges")
        default: nil
        }
    }

    private func configure(_ cell: UICollectionViewListCell, _ item: Item) {
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .cardBackground
        cell.backgroundConfiguration = background
        cell.accessories = target(of: item) == nil ? [] : [.disclosureIndicator()]
        let insights = insights, scope = selectedYear
        switch item {
        case .stats:
            cell.backgroundConfiguration = .clear()
            cell.contentConfiguration = UIHostingConfiguration {
                InsightsHero(insights: insights, since: scope == nil ? since : nil, showsNew: scope != nil,
                             openCities: { [weak self] in self?.push(self?.citiesList()) },
                             openCountries: { [weak self] in self?.push(self?.countriesList()) })
            }
            .margins(.all, 0)
        case .year(let year):
            let counts = insights.yearCounts(for: [year]).first ?? InsightsYear(year: year)
            cell.contentConfiguration = UIHostingConfiguration { InsightsYearRow(counts: counts) }
        case .calendar(let year):
            let days = insights.days.filter { $0.key.hasPrefix(String(year)) }
            cell.contentConfiguration = UIHostingConfiguration {
                InsightsCalendar(year: year, days: days) { [weak self] day in self?.push(FootprintBrowserViewController.day(day)) }
            }
        case .time:
            cell.contentConfiguration = UIHostingConfiguration { FootprintClassificationSummary(insights: insights) }
        case .placeTypes:
            var content = UIListContentConfiguration.cell()
            content.text = String(localized: "By Place Type")
            cell.contentConfiguration = content
        case .country(let code):
            guard let country = insights.firsts.countries.first(where: { $0.countryCode == code }) else { return }
            let date = FootprintFormat.date(country.first.firstAt)
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(Self.country(code), subtitle: FootprintPlaceNames.shared.name(country.first), symbol: "globe.asia.australia", color: .accentColor) {
                    Text(date).monospacedDigit()
                }
            }
        case .first(let key):
            guard let city = insights.firsts.first(where: { Self.key($0) == key }) else { return }
            let date = FootprintFormat.date(city.firstAt, scope: scope)
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(FootprintPlaceNames.shared.name(city), subtitle: Self.country(city.countryCode), symbol: "mappin", color: .accentColor) {
                    Text(date).monospacedDigit()
                }
            }
        case .allFirsts:
            var content = UIListContentConfiguration.cell()
            content.text = scope == nil ? String(localized: "All \(insights.firsts.count) Cities") : String(localized: "All \(insights.firsts.count) New Cities")
            content.textProperties.color = .accent
            cell.contentConfiguration = content
        case .edge(let edge):
            let (title, place, value, symbol) = describe(edge)
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(title, subtitle: place, symbol: symbol, color: .kin) { Text(value).monospacedDigit() }
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath).flatMap(target) != nil
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        if case .year(let year) = item, let index = years.firstIndex(of: year) {
            range = index + 1
            setNeedsUpdateProperties()
            collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: true)
            return
        }
        push(target(of: item)?())
    }

    private func push(_ controller: UIViewController?) {
        guard let controller else { return }
        navigationController?.pushViewController(controller, animated: true)
    }
}
