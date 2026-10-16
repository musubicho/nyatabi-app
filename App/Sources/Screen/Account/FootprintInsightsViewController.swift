import LedgerDomain
import SwiftUI
import UIKit

final class FootprintInsightsViewController: UIViewController {
    enum Section: Hashable { case stats, calendar, time, firsts, edges }
    enum Edge: Hashable { case north, south, farthest, longest }
    enum Item: Hashable { case stats, calendar(Int), time, first(String), edge(Edge) }

    private let recorder = FootprintRecorder.shared
    private let year = Calendar.current.component(.year, from: .now)
    private var years = [Calendar.current.component(.year, from: Date())]
    private var rangeTitles: [String] { [String(localized: "All Time")] + years.map(String.init) }
    private let rangeScroll = UIScrollView()
    private let rangeStack = UIStackView()
    private var range = 0
    private var insights = FootprintInsights()
    private var cities: [LifetimeCity] = []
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
            let start = Calendar.current.component(.year, from: first)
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
        var configuration: UIButton.Configuration = selected ? .prominentGlass() : .glass()
        configuration.title = title
        configuration.baseForegroundColor = selected ? .white : .label
        configuration.contentInsets = NSDirectionalEdgeInsets(top: Spacing.s, leading: 14, bottom: Spacing.s, trailing: 14)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .subheadline).appScaledFont(for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 22)
            return attributes
        }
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

    private func interval(for range: Int) -> DateInterval {
        guard range > 0, let interval = Calendar.current.dateInterval(of: .year, for: Calendar.current.date(from: DateComponents(year: years.indices.contains(range - 1) ? years[range - 1] : year)) ?? .now)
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
        collectionView.allowsSelection = false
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
        let shownYears = range == 0 ? years : [years.indices.contains(range - 1) ? years[range - 1] : year]
        snapshot.appendItems(shownYears.map(Item.calendar), toSection: .calendar)
        snapshot.appendItems([.time], toSection: .time)
        if !insights.firsts.isEmpty {
            snapshot.appendSections([.firsts])
            snapshot.appendItems(insights.firsts.map { .first("\($0.countryCode)/\($0.city)") }, toSection: .firsts)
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
        let insights = insights
        switch item {
        case .stats:
            cell.backgroundConfiguration = .clear()
            cell.contentConfiguration = UIHostingConfiguration { InsightsStatGrid(insights: insights) }.margins(.all, 0)
        case .calendar(let year):
            let days = insights.days.filter { $0.key.hasPrefix(String(year)) }
            cell.contentConfiguration = UIHostingConfiguration { InsightsCalendar(year: year, days: days) }
        case .time:
            cell.contentConfiguration = UIHostingConfiguration {
                FootprintClassificationSummary(insights: insights)
            }
        case .first(let key):
            guard let city = insights.firsts.first(where: { "\($0.countryCode)/\($0.city)" == key }) else { return }
            let country = Locale.current.localizedString(forRegionCode: city.countryCode) ?? city.countryCode
            let date = city.firstAt.formatted(.dateTime.month(.abbreviated).day())
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(city.city, subtitle: country, symbol: "mappin", color: .accentColor) { Text(date).monospacedDigit() }
            }
        case .edge(let edge):
            let (title, place, value, symbol) = describe(edge)
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(title, subtitle: place, symbol: symbol, color: .kin) { Text(value).monospacedDigit() }
            }
        }
    }

    private func describe(_ edge: Edge) -> (String, String, String, String) {
        switch edge {
        case .north:
            let point = insights.northernmost?.point
            return (String(localized: "Northernmost"), name(point), latitude(point), "location")
        case .south:
            let point = insights.southernmost?.point
            return (String(localized: "Southernmost"), name(point), latitude(point), "location")
        case .farthest:
            return (String(localized: "Farthest from Home"), name(insights.farthest?.point), TrailTrip.distance(insights.farthest?.value ?? 0), "house")
        case .longest:
            let day = insights.longestDay
            let date = day.flatMap { LocalClock.instant($0.date, "12:00", TimeZone.current.identifier) }?.formatted(.dateTime.year().month(.abbreviated).day()) ?? ""
            return (String(localized: "Longest Day"), date, TrailTrip.distance(day?.meters ?? 0), "figure.walk")
        }
    }

    private func name(_ point: GeoPoint?) -> String {
        guard let point, let city = cities.min(by: { $0.center.meters(to: point) < $1.center.meters(to: point) }), city.center.meters(to: point) < 50_000
        else { return point.map { String(format: "%.3f, %.3f", $0.latitude, $0.longitude) } ?? "" }
        return city.city
    }

    private func latitude(_ point: GeoPoint?) -> String {
        guard let point else { return "" }
        let value = abs(point.latitude).formatted(.number.precision(.fractionLength(2)))
        return point.latitude >= 0 ? String(localized: "\(value)° N") : String(localized: "\(value)° S")
    }
}
