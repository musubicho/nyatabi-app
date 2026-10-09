import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

final class JourneyMapPanelController: UIViewController {
    struct State {
        var date: String?
        var selection: JourneyMapSelection?
        var alternatives: [JourneyMapSelection] = []
        var showsIdeas = false
        var showsExpenses = false
        var notice: String?
        var movedEvent: JourneyMapDay.Event?
        var showsCompanions = false
    }

    enum Section: Hashable { case messages, title(String), companions, choices, timeline, canceled, footprint, overview, ideas, expenses }

    enum Item: Hashable {
        case message(String), title(String), moved(String), choice(JourneyMapSelection), event(String, selected: Bool), leg(String)
        case note(Section, String), spacer(Section), canceledHeader, canceled(EntityID), footprint, companion(EntityID), overview(String), idea(EntityID, selected: Bool), expense(EntityID, selected: Bool)
    }

    let model: JourneyMapModel
    var state = State() { didSet { setNeedsUpdateProperties() } }
    var onSelect: (JourneyMapSelection) -> Void = { _ in }
    var onDate: (String) -> Void = { _ in }
    var onCompanionAction: (EntityID, CompanionAction) -> Void = { _, _ in }
    var onEdit: (Plan) -> Void = { _ in }
    var onExpense: (LedgerRow) -> Void = { _ in }
    var onReveal: (Plan?) -> Void = { _ in }
    var onClose: () -> Void = {}
    var onHeaderHeight: (CGFloat) -> Void = { _ in }
    var onLayout: () -> Void = {}
    var glass = true {
        didSet {
            guard glass != oldValue, isViewLoaded else { return }
            collectionView.collectionViewLayout.invalidateLayout()
            setNeedsUpdateProperties()
        }
    }
    private let header = UIHostingController(rootView: JourneyMapPanelHeader(title: "", subtitle: "", showsClose: false, onClose: {}))
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var headerHeight: CGFloat = 0
    private var canceledExpanded = false
    private var actionError: String?
    private var scrolledTo: JourneyMapSelection?
    private var shownDate: String??
    private var day: JourneyMapDay? { state.date.flatMap(model.day) }

    init(model: JourneyMapModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityIdentifier = "journey-map-panel"
        addChild(header)
        header.sizingOptions = .intrinsicContentSize
        header.view.backgroundColor = .clear
        header.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header.view)
        header.didMove(toParent: self)

        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self, let section = dataSource.sectionIdentifier(for: index) else { return nil }
            let bare = if case .title = section { true } else { section == .messages }
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.backgroundColor = .clear
            config.showsSeparators = !bare && section != .timeline
            config.separatorConfiguration.color = .separator
            config.itemSeparatorHandler = { [weak self] indexPath, separator in
                var separator = separator
                let items = self?.dataSource.snapshot().itemIdentifiers(inSection: section) ?? []
                let next = items.indices.contains(indexPath.item + 1) ? items[indexPath.item + 1] : nil
                if next == nil || next.map({ if case .spacer = $0 { true } else { false } }) == true {
                    separator.bottomSeparatorVisibility = .hidden
                }
                return separator
            }
            let layoutSection = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            let card = NSDirectionalEdgeInsets(top: Spacing.s, leading: Spacing.l, bottom: Spacing.s, trailing: Spacing.l)
            layoutSection.contentInsets = bare ? NSDirectionalEdgeInsets(top: Spacing.s, leading: Spacing.l, bottom: 0, trailing: Spacing.l) : card
            if !bare, !glass {
                let background = NSCollectionLayoutDecorationItem.background(elementKind: JourneyCardBackground.kind)
                background.contentInsets = card
                layoutSection.decorationItems = [background]
            }
            return layoutSection
        }
        layout.register(JourneyCardBackground.self, forDecorationViewOfKind: JourneyCardBackground.kind)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.allowsSelection = false
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            header.view.topAnchor.constraint(equalTo: view.topAnchor),
            header.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: header.view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            self?.configure(cell, item)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: item)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = header.view.frame.maxY
        if height > 0, abs(height - headerHeight) > 0.5 {
            headerHeight = height
            onHeaderHeight(height)
        }
        onLayout()
    }

    override func updateProperties() {
        super.updateProperties()
        guard isViewLoaded else { return }
        let day = day
        header.rootView = JourneyMapPanelHeader(title: title(day), subtitle: subtitle(day),
                                                showsClose: !glass || traitCollection.preferredContentSizeCategory.isAccessibilityCategory,
                                                onClose: { [weak self] in self?.onClose() })
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        var messages: [Item] = [actionError ?? model.error ?? state.notice].compactMap { $0.map(Item.message) }
        if let moved = state.movedEvent { messages.append(.moved(moved.id)) }
        append(&snapshot, .messages, messages)
        if state.showsCompanions {
            let companions = CompanionLocations.shared.companions(in: model.ledger.id)
            append(&snapshot, .companions, title: String(localized: "Companions"),
                   companions.isEmpty ? [.note(.companions, String(localized: "No companions in this trip yet"))] : companions.map { .companion($0.id) } + [.spacer(.companions)])
        }
        append(&snapshot, .choices, title: String(localized: "At This Place"), state.alternatives.map(Item.choice))
        if let day {
            var rows: [Item] = []
            for event in day.events {
                rows.append(.event(event.id, selected: state.selection == .event(event.id)))
                if let leg = day.legs.first(where: { $0.from.id == event.id }) { rows.append(.leg(leg.id)) }
            }
            // An inset-grouped section under-sizes its last self-sizing row by ~11pt, clipping a selected row's actions.
            append(&snapshot, .timeline, rows.isEmpty ? [.note(.timeline, String(localized: "No plans for this day"))] : rows + [.spacer(.timeline)])
            if !day.canceled.isEmpty {
                append(&snapshot, .canceled, [.canceledHeader] + (canceledExpanded ? day.canceled.map { .canceled($0.id) } : []))
            }
        } else {
            if !model.visits.isEmpty || FootprintRecorder.shared.hasTrack(for: model.ledger) { append(&snapshot, .footprint, [.footprint]) }
            append(&snapshot, .overview, model.days.map { .overview($0.date) })
        }
        if state.showsIdeas {
            append(&snapshot, .ideas, title: String(localized: "Want to Go"), model.ideas.isEmpty ? [.note(.ideas, String(localized: "No places saved yet"))] : model.ideas.map { .idea($0.id, selected: state.selection == .idea($0.id)) } + [.spacer(.ideas)])
        }
        if state.showsExpenses {
            let rows = model.expenses.filter { state.date == nil || model.expenseDate($0) == state.date }
            append(&snapshot, .expenses, title: String(localized: "Expenses"), rows.isEmpty ? [.note(.expenses, String(localized: "No expenses for this day"))] : rows.map { .expense($0.id, selected: state.selection == .expense($0.id)) } + [.spacer(.expenses)])
        }
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(existing.contains))
        dataSource.apply(snapshot, animatingDifferences: false)
        if shownDate != .some(state.date) {
            shownDate = .some(state.date)
            collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
        }
        scrollToSelection()
    }

    private func append(_ snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>, _ section: Section, title: String? = nil, _ items: [Item]) {
        guard !items.isEmpty else { return }
        if let title {
            snapshot.appendSections([.title(title)])
            snapshot.appendItems([.title(title)], toSection: .title(title))
        }
        snapshot.appendSections([section])
        snapshot.appendItems(items, toSection: section)
    }

    private func scrollToSelection() {
        guard state.selection != scrolledTo else { return }
        scrolledTo = state.selection
        guard let item = state.selection.map(item(for:)), let indexPath = dataSource.indexPath(for: item) else { return }
        collectionView.layoutIfNeeded()
        guard let frame = collectionView.layoutAttributesForItem(at: indexPath)?.frame else { return }
        collectionView.scrollRectToVisible(frame.insetBy(dx: 0, dy: -Spacing.s), animated: view.window != nil)
    }

    private func item(for selection: JourneyMapSelection) -> Item {
        switch selection {
        case .event(let id): .event(id, selected: true)
        case .idea(let id): .idea(id, selected: true)
        case .expense(let id): .expense(id, selected: true)
        }
    }

    private func configure(_ cell: UICollectionViewListCell, _ item: Item) {
        cell.backgroundConfiguration = .clear()
        let select: (JourneyMapSelection) -> Void = { [weak self] in self?.onSelect($0) }
        let edit: (Plan) -> Void = { [weak self] in self?.onEdit($0) }
        let expense: (LedgerRow) -> Void = { [weak self] in self?.onExpense($0) }
        switch item {
        case .title(let text):
            cell.contentConfiguration = UIHostingConfiguration {
                Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }.margins(.vertical, Spacing.xs).margins(.horizontal, Spacing.xs).minSize(height: 0)
        case .message(let text):
            cell.backgroundConfiguration = .clear()
            cell.contentConfiguration = UIHostingConfiguration { JourneyMessageRow(text: text, action: nil) }.margins(.horizontal, Spacing.s)
        case .moved(let id):
            cell.backgroundConfiguration = .clear()
            let event = model.days.flatMap(\.events).first { $0.id == id }
            let label = event.flatMap { LocalClock.day($0.date).map(DayHeaderView.label(for:)) } ?? ""
            cell.contentConfiguration = UIHostingConfiguration {
                JourneyMessageRow(text: String(localized: "Plan moved to \(label)"), action: { select(.event(id)) })
            }.margins(.horizontal, Spacing.s)
        case .choice(let target):
            cell.contentConfiguration = UIHostingConfiguration { [model, state] in
                JourneyChoiceRow(model: model, target: target, showsDate: state.date == nil, onSelect: select)
            }
        case .event(let id, let selected):
            guard let day, let index = day.events.firstIndex(where: { $0.id == id }) else { cell.contentConfiguration = nil; return }
            let event = day.events[index]
            let incoming = index > 0 ? JourneyTimelineEventRow.rail(day, from: day.events[index - 1], to: event) : nil
            let outgoing = JourneyTimelineEventRow.rail(day, from: event, to: day.events.indices.contains(index + 1) ? day.events[index + 1] : nil)
            let reveal: (Plan?) -> Void = { [weak self] in self?.onReveal($0) }
            cell.contentConfiguration = UIHostingConfiguration { [model, state] in
                JourneyTimelineEventRow(model: model, day: day, event: event, incoming: incoming, outgoing: outgoing,
                                        selected: selected, onSelect: select, onEdit: edit, onExpense: expense, onReveal: reveal)
            }.margins(.all, 0)
        case .leg(let id):
            guard let leg = day?.legs.first(where: { $0.id == id }) else { cell.contentConfiguration = nil; return }
            cell.contentConfiguration = UIHostingConfiguration { [model] in JourneyTimelineLegRow(model: model, leg: leg) }.margins(.all, 0)
        case .spacer:
            cell.contentConfiguration = UIHostingConfiguration { Color.clear.frame(height: Spacing.xs) }.margins(.all, 0).minSize(height: 0)
        case .note(_, let text):
            cell.contentConfiguration = UIHostingConfiguration { Text(text).font(.subheadline).foregroundStyle(.secondary) }
        case .canceledHeader:
            cell.contentConfiguration = UIHostingConfiguration { [day, canceledExpanded] in
                JourneyCanceledHeaderRow(count: day?.canceled.count ?? 0, expanded: canceledExpanded) { [weak self] in
                    self?.canceledExpanded.toggle()
                    self?.setNeedsUpdateProperties()
                }
            }
        case .canceled(let id):
            guard let plan = day?.canceled.first(where: { $0.id == id }) else { cell.contentConfiguration = nil; return }
            cell.contentConfiguration = UIHostingConfiguration { [model] in
                JourneyCanceledRow(plan: plan, canRestore: !model.readOnly) { [weak self] in
                    self?.perform { try model.store.setPlanCanceled(id: id, false) }
                }
            }
        case .companion(let deviceId):
            guard let companion = CompanionLocations.shared.companions(in: model.ledger.id).first(where: { $0.id == deviceId }) else { cell.contentConfiguration = nil; return }
            let act: (CompanionAction) -> Void = { [weak self] in self?.onCompanionAction(deviceId, $0) }
            cell.contentConfiguration = UIHostingConfiguration { CompanionPanelRow(companion: companion, onAction: act) }
        case .footprint:
            cell.contentConfiguration = UIHostingConfiguration { [model] in FootprintSummaryRow(model: model) }.margins(.horizontal, 0)
        case .overview(let date):
            guard let day = model.day(date) else { cell.contentConfiguration = nil; return }
            let open: (String) -> Void = { [weak self] in self?.onDate($0) }
            cell.contentConfiguration = UIHostingConfiguration { [model] in JourneyOverviewRow(model: model, day: day, onDate: open) }
        case .idea(let id, let selected):
            guard let plan = model.ideas.first(where: { $0.id == id }) else { cell.contentConfiguration = nil; return }
            cell.contentConfiguration = UIHostingConfiguration { [model, state] in
                JourneyIdeaRow(model: model, plan: plan, date: state.date, selected: selected,
                               onSelect: select, onEdit: edit, onExpense: expense) { [weak self] plan, date in
                    self?.perform { _ = try model.store.updatePlan(id: plan.id, plan.draft.moved(to: date)) }
                }
            }
        case .expense(let id, let selected):
            guard let row = model.expenses.first(where: { $0.id == id }) else { cell.contentConfiguration = nil; return }
            cell.contentConfiguration = UIHostingConfiguration { [model, state] in
                JourneyExpenseRow(model: model, row: row, selected: selected, onSelect: select, onExpense: expense)
            }
        }
    }

    private func title(_ day: JourneyMapDay?) -> String {
        guard let date = state.date else { return String(localized: "Whole trip") }
        if let index = model.tripDay(date) { return TripDayText.day(index) }
        return LocalClock.day(date).map(DayHeaderView.label(for:)) ?? date
    }

    private func subtitle(_ day: JourneyMapDay?) -> String {
        guard let day else {
            let stops = model.days.reduce(0) { $0 + $1.events.filter { $0.number != nil }.count }
            return [range, String(localized: "\(stops) stops")].compactMap { $0 }.joined(separator: " · ")
        }
        let stops = day.events.filter { $0.number != nil }.count
        let travel = model.groundTravelTime(day).map { String(localized: "about \(TravelModeStyle.duration($0)) of travel") }
        return [String(localized: "\(stops) stops"), travel].compactMap { $0 }.joined(separator: " · ")
    }

    private var range: String? {
        func date(_ value: String?) -> Date? { value.flatMap(LocalClock.day).flatMap(Calendar.current.date(from:)) }
        guard let start = date(model.ledger.startsOn), let end = date(model.ledger.endsOn) else { return nil }
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return "\(start.formatted(style)) – \(end.formatted(style))"
    }

    private func perform(_ action: () throws -> Void) {
        do { try action(); actionError = nil } catch { actionError = NetworkFailure.message(error) }
        setNeedsUpdateProperties()
    }
}

final class JourneyCardBackground: UICollectionReusableView {
    static let kind = "journey-card"

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .cardBackground
        layer.cornerRadius = Spacing.radius
        layer.cornerCurve = .continuous
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
