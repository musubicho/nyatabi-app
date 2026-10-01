import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

final class HomeViewController: UICollectionViewController {
    private enum Section: Hashable { case hero, trips, ledgers, archived }
    private enum Item: Hashable { case empty, hero(EntityID), ledger(EntityID), archivedToggle }
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    var rows: [HomeRow] = []
    var targetChoice: HomeTarget?
    var targetChosenExplicitly = false
    var composing = false
    let composer = ChatComposerView()
    let targetButton = UIButton(type: .system)
    let targetRow = UIView()
    let bottomBar = UIStackView()
    private let profileButton = UIButton(type: .custom)
    private var showsArchived = false
    private var active: [HomeRow] { rows.filter { $0.ledger.archivedAt == nil } }
    var choosable: [HomeRow] {
        active.filter { !$0.isReadOnly && (TripStage(ledger: $0.ledger, now: Date()) != .finished || $0.id == target?.id) }
    }
    var target: HomeRow? {
        let writable = Set(active.filter { !$0.isReadOnly }.map(\.id))
        return HomePicker.target(targetChoice, ledgers: active.map(\.ledger), writable: writable, now: Date())
            .flatMap { ledger in active.first { $0.id == ledger.id } }
    }
    var hero: HomeRow? {
        HomePicker.featured(active.map(\.ledger), now: Date()).flatMap { featured in active.first { $0.id == featured.id } }
    }
    private var observation: AnyDatabaseCancellable?
    private var clockTimer: Timer?
    private var profileObservation: AnyDatabaseCancellable?

    init() {
        super.init(collectionViewLayout: UICollectionViewFlowLayout())
        clearsSelectionOnViewWillAppear = true
        title = "账本"
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.titleView = UIView()
        let brand = UIBarButtonItem(customView: BrandMark())
        brand.hidesSharedBackground = true
        navigationItem.leftBarButtonItem = brand
        let newTrip = UIAction(title: "新旅行", image: MusubiIcon.uiImage(for: "airplane")) { [weak self] _ in self?.create(.trip) }
        newTrip.accessibilityIdentifier = "home-new-trip"
        let newLedger = UIAction(title: "新账本", image: MusubiIcon.uiImage(for: "book.closed")) { [weak self] _ in self?.create(.ledger) }
        newLedger.accessibilityIdentifier = "home-new-ledger"
        let joinNearby = UIAction(title: "加入附近的旅行或账本", image: UIImage(systemName: "person.2.wave.2")) { [weak self] _ in
            self?.navigationController?.pushViewController(JoinNearbyViewController(), animated: true)
        }
        joinNearby.accessibilityIdentifier = "home-join-nearby"
        let add = UIBarButtonItem(image: UIImage(systemName: "plus"), menu: UIMenu(children: [newTrip, newLedger, joinNearby]))
        add.accessibilityLabel = "添加"
        add.accessibilityIdentifier = "home-add"
        profileButton.accessibilityLabel = "我的"
        profileButton.addAction(UIAction { [weak self] _ in self?.presentSettings() }, for: .primaryActionTriggered)
        #if DEBUG
        profileButton.menu = UIMenu(children: [
            UIAction(title: "应用设置", image: UIImage(systemName: "gearshape")) { [weak self] _ in self?.presentSettings() },
            UIAction(title: "Debug", image: UIImage(systemName: "ladybug")) { [weak self] _ in
                self?.navigationController?.pushViewController(DebugViewController(), animated: true)
            },
        ])
        profileButton.showsMenuAsPrimaryAction = true
        profileButton.accessibilityIdentifier = "debug-open"
        #endif
        let profile = UIBarButtonItem(customView: profileButton)
        navigationItem.rightBarButtonItems = [profile, .fixedSpace(0), add]
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in self.refreshProfile() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func loadView() {
        super.loadView()
        let list = collectionView!
        view = UIView()
        view.backgroundColor = Washi.background
        list.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(list)
        NSLayoutConstraint.activate([
            list.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            list.topAnchor.constraint(equalTo: view.topAnchor),
            list.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.navigationBar.prefersLargeTitles = true
        reclaimComposer()
        refreshForClock()
    }

    @objc func refreshForClock() {
        reload()
        updateComposer()
        clockTimer?.invalidate()
        guard let hero, let next = TripProgress.nextPlan(hero.plans, now: Date(), timeZone: HomePicker.zone(of: hero.ledger)),
              let start = LocalClock.instant(next.startDate, next.startTime, HomePicker.zone(of: hero.ledger).identifier) else { return }
        clockTimer = Timer.scheduledTimer(withTimeInterval: max(1, start.timeIntervalSinceNow + 1), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshForClock() }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureCollectionView()
        configureComposer()
        NotificationCenter.default.addObserver(self, selector: #selector(refreshForClock), name: UIApplication.willEnterForegroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshForClock), name: UIApplication.significantTimeChangeNotification, object: nil)
        let actorId = AppServices.actorId
        profileObservation = ValueObservation.tracking { try Profile.fetchOne($0, key: actorId) }.start(
            in: AppServices.store.writer, scheduling: .immediate, onError: { _ in }, onChange: { [weak self] _ in self?.refreshProfile() })
        observation = ValueObservation.tracking { db in
            let calendar = Calendar.current
            let dayStart = calendar.startOfDay(for: Date())
            let today = dayStart..<(calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400))
            return try Ledger.filter(Column("deletedAt") == nil).order(Column("createdAt").desc).fetchAll(db).map { ledger -> HomeRow in
                let stats = try LedgerStore.fetchStats(db, ledgerId: ledger.id)
                let settlement = try LedgerStore.fetchSettlement(db, ledgerId: ledger.id)
                let me = try Member.filter(Column("ledgerId") == ledger.id.description && Column("actorId") == actorId.description).fetchOne(db)?.participantId
                let net = settlement.rows.first { $0.participantId == me }?.net
                let incomplete = !stats.missingRates.isEmpty || !settlement.missingRates.isEmpty
                let status: String
                let tone: HomeRow.Tone
                if incomplete { status = "缺少汇率"; tone = .warning }
                else if let net, net.minor != 0 {
                    status = "\(net.minor > 0 ? "你应收" : "你应付") \(Money(minor: abs(net.minor), currency: net.currency).formatted)"
                    tone = net.minor > 0 ? .receive : .owe
                } else { status = stats.categories.isEmpty ? "还没有消费" : "已两清"; tone = .neutral }
                let todayStats = try LedgerStore.fetchStats(db, ledgerId: ledger.id, in: today)
                let todayCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM expense WHERE ledgerId = ? AND deletedAt IS NULL AND occurredAt >= ? AND occurredAt < ?",
                                                  arguments: [ledger.id.description, today.lowerBound, today.upperBound]) ?? 0
                let people = try Participant.filter(Column("ledgerId") == ledger.id.description && Column("deletedAt") == nil).order(Column("createdAt")).fetchAll(db)
                let lastMerchant = try String.fetchOne(db, sql: "SELECT merchant FROM expense WHERE ledgerId = ? AND deletedAt IS NULL ORDER BY occurredAt DESC LIMIT 1",
                                                       arguments: [ledger.id.description])
                let activity = try Row.fetchOne(db, sql: """
                        SELECT COUNT(*) AS count, MIN(occurredAt) AS first, MAX(COALESCE(endsAt, occurredAt)) AS last, MAX(createdAt) AS touched
                        FROM expense WHERE ledgerId = ? AND deletedAt IS NULL
                        """, arguments: [ledger.id.description])
                return HomeRow(
                    ledger: ledger,
                    members: people.count,
                    total: Money(minor: stats.categories.reduce(0) { $0 + $1.total.minor }, currency: stats.currency),
                    status: status, tone: tone, net: net,
                    today: Money(minor: todayStats.categories.reduce(0) { $0 + $1.total.minor }, currency: stats.currency),
                    todayCount: todayCount,
                    faces: people.map { .init(name: $0.name, avatar: $0.avatar) },
                    lastMerchant: lastMerchant,
                    expenseCount: activity?["count"] ?? 0,
                    firstAt: activity?["first"], lastAt: activity?["last"],
                    touchedAt: activity?["touched"] ?? ledger.createdAt,
                    isReadOnly: try LedgerStore.isLedgerReadOnly(db, ledgerId: ledger.id),
                    plans: !ledger.isTrip ? [] : try LedgerStore.fetchPlans(db, ledgerId: ledger.id)
                )
            }.sorted { $0.touchedAt > $1.touchedAt }
        }.start(
            in: AppServices.store.writer,
            scheduling: .immediate,
            onError: { [weak self] error in self?.showError(error) },
            onChange: { [weak self] ledgers in self?.render(ledgers) }
        )
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let covered = max(0, view.bounds.maxY - bottomBar.frame.minY - view.safeAreaInsets.bottom) + Spacing.s
        if collectionView.contentInset.bottom != covered {
            collectionView.contentInset.bottom = covered
            collectionView.verticalScrollIndicatorInsets.bottom = covered
        }
    }

    override func updateProperties() {
        super.updateProperties()
        updateSignInNotice()
    }

    func create(_ kind: CreateLedgerView.Kind) {
        let me = try? AppServices.store.profile()
        let form = CreateLedgerView(kind: kind, me: me) { [weak self] input in
            let (ledger, _) = try AppServices.store.createLedger(
                name: input.name, type: input.cover ?? "", currency: input.currency, settlementCurrency: input.settlementCurrency, note: input.note,
                startsOn: input.startsOn, endsOn: input.endsOn, members: input.members, myName: input.myName)
            self?.dismiss(animated: true) { [weak self] in
                self?.openLedger(ledger)
            }
        }
        present(UIHostingController(rootView: form), animated: true)
    }

    func openLedger(_ ledger: Ledger) {
        UserDefaults.standard.set(ledger.id.description, forKey: "lastOpenedLedger")
        navigationController?.pushViewController(LedgerViewController(ledger: ledger), animated: true)
    }

    func showError(_ error: Error, offersAISettings: Bool = false) {
        let alert = UIAlertController(title: "暂时无法完成", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        if offersAISettings { alert.addLocalAISettings(from: self) }
        present(alert, animated: true)
    }

    private func presentSettings() {
        present(UINavigationController(rootViewController: AgentSettingsViewController()), animated: true)
    }

    private func refreshProfile() {
        let profile = try? AppServices.store.profile()
        let name = profile?.displayName.isEmpty == false ? profile!.displayName : "我"
        profileButton.showProfile(name: name, avatar: profile?.avatar)
        profileButton.accessibilityValue = name
    }

    private func render(_ rows: [HomeRow]) {
        self.rows = rows
        refreshForClock()
    }

    private func confirmArchive(_ row: HomeRow) {
        let archive = { [weak self] in
            guard let self, perform({ try AppServices.store.archiveLedger(id: row.id) }) else { return }
            Toast.show("「\(row.ledger.name)」已完成") {
                try AppServices.store.unarchiveLedger(id: row.id)
            }
        }
        guard row.tone != .neutral else { return archive() }
        let alert = UIAlertController(title: "还有没结清的余额", message: "「\(row.ledger.name)」\(row.status)。仍要标记为已完成吗？", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "仍然完成", style: .default) { _ in archive() })
        present(alert, animated: true)
    }

    private func confirmDelete(_ row: HomeRow) {
        let sheet = UIAlertController(title: "删除「\(row.ledger.name)」？", message: "账本和其中的 \(row.expenseCount) 笔账目都会移除，可以撤销。", preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "删除账本", style: .destructive) { [weak self] _ in
            guard let self, perform({ try AppServices.store.deleteLedger(id: row.id) }) else { return }
            Toast.show("已删除「\(row.ledger.name)」") {
                try AppServices.store.restoreLedger(id: row.id)
            }
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(sheet, animated: true)
    }

    @discardableResult
    private func perform(_ change: () throws -> Void) -> Bool {
        do {
            try change()
            return true
        } catch {
            showError(error)
            return false
        }
    }
    private func configureCollectionView() {
        var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        configuration.backgroundColor = .clear
        configuration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self, case .ledger = dataSource.itemIdentifier(for: indexPath), let row = row(at: indexPath), !row.isReadOnly else { return nil }
            let delete = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
                self?.confirmDelete(row)
                done(false)
            }
            let archived = row.ledger.archivedAt != nil
            let archive = UIContextualAction(style: .normal, title: archived ? "重新打开" : "完成") { [weak self] _, _, done in
                guard let self else { done(false); return }
                if archived { perform { try AppServices.store.unarchiveLedger(id: row.id) } } else { confirmArchive(row) }
                done(false)
            }
            archive.backgroundColor = archived ? .kin : .tintColor
            return UISwipeActionsConfiguration(actions: [delete, archive])
        }
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            var section = configuration
            let kind = self?.dataSource?.sectionIdentifier(for: index)
            let listed = kind == .trips || kind == .ledgers
            section.headerMode = listed ? .supplementary : .none
            if !listed { section.showsSeparators = false }
            let layout = NSCollectionLayoutSection.list(using: section, layoutEnvironment: environment)
            if kind == .hero { layout.contentInsets.top = Spacing.xs }
            return layout
        }
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .interactive
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in
            cell.configurationUpdateHandler = nil
            switch item {
            case .empty:
                cell.contentConfiguration = UIHostingConfiguration {
                    HomeEmptyView { [weak self] in self?.create(.trip) }
                }.margins(.all, 0)
                cell.backgroundConfiguration = .clear()
                return
            case .hero(let id):
                guard let row = rows.first(where: { $0.id == id }) else { return }
                let now = Date()
                cell.contentConfiguration = UIHostingConfiguration {
                    HomeHeroView(row: row, day: TripDay(startsOn: row.ledger.startsOn, endsOn: row.ledger.endsOn, on: now),
                                   stage: TripStage(ledger: row.ledger, now: now),
                                   next: TripProgress.nextPlan(row.plans, now: now, timeZone: HomePicker.zone(of: row.ledger)),
                                   onScan: { [weak self] source in self?.scan(row.ledger, source: source) },
                                   onWrite: { [weak self] in self?.writeManually(in: row.ledger) },
                                   onOpen: { [weak self] in self?.openLedger(row.ledger) },
                                   onNavigate: { [weak self] plan in self?.navigate(to: plan) })
                }.margins(.all, 0)
                cell.backgroundConfiguration = .clear()
                return
            case .archivedToggle:
                let count = rows.count { $0.ledger.archivedAt != nil }
                let open = showsArchived
                cell.contentConfiguration = UIHostingConfiguration {
                    HStack(spacing: Spacing.s) {
                        Text("已完成 · \(count) 本").font(.subheadline).foregroundStyle(.secondary)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(open ? 0 : -90))
                        Spacer()
                        SettledStamp(size: 28)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("已完成 \(count) 本")
                    .accessibilityAddTraits(.isButton)
                }.margins(.horizontal, Spacing.xs).margins(.vertical, Spacing.s)
                cell.backgroundConfiguration = .clear()
                return
            case .ledger(let id):
                guard let row = rows.first(where: { $0.id == id }) else { return }
                cell.contentConfiguration = UIHostingConfiguration {
                    HomeRowView(row: row)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                }.margins(.vertical, 0).margins(.horizontal, Spacing.m)
                cell.configurationUpdateHandler = { cell, state in
                    var background = UIBackgroundConfiguration.listGroupedCell().updated(for: state)
                    if !state.isHighlighted && !state.isSelected { background.backgroundColor = .cardBackground }
                    cell.backgroundConfiguration = background
                }
            }
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [unowned self] cell, _, indexPath in
            let title = dataSource.sectionIdentifier(for: indexPath.section) == .trips ? "其他旅行" : "长期账本"
            cell.contentConfiguration = UIHostingConfiguration {
                HStack(spacing: Spacing.s) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color.accentColor).frame(width: 7, height: 7).rotationEffect(.degrees(45))
                    Text(title).font(.custom("Hiragino Mincho ProN", size: 16).weight(.heavy))
                }
                .accessibilityAddTraits(.isHeader)
            }.margins(.horizontal, Spacing.xs).margins(.bottom, Spacing.xs)
        }
        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) { view, indexPath, id in
            view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: id)
        }
        dataSource.supplementaryViewProvider = { view, _, indexPath in
            view.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
        reload()
    }

    private func reload() {
        guard isViewLoaded else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        let hero = hero
        if let hero {
            snapshot.appendSections([.hero])
            snapshot.appendItems([.hero(hero.id)], toSection: .hero)
        }
        let now = Date()
        let trips = HomePicker.otherTrips(active.map(\.ledger), featured: hero?.ledger, now: now)
        if !trips.isEmpty {
            snapshot.appendSections([.trips])
            snapshot.appendItems(trips.map { .ledger($0.id) }, toSection: .trips)
        }
        let ledgers = active.filter { $0.id != hero?.id && TripStage(ledger: $0.ledger, now: now) == nil }
        if !ledgers.isEmpty {
            snapshot.appendSections([.ledgers])
            snapshot.appendItems(ledgers.map { .ledger($0.id) }, toSection: .ledgers)
        }
        let archived = rows.filter { $0.ledger.archivedAt != nil }
        if !archived.isEmpty {
            snapshot.appendSections([.archived])
            snapshot.appendItems([.archivedToggle] + (showsArchived ? archived.map { .ledger($0.id) } : []), toSection: .archived)
        }
        if rows.isEmpty, !snapshot.sectionIdentifiers.contains(.ledgers) {
            snapshot.appendSections([.ledgers])
            snapshot.appendItems([.empty])
        }
        let previous = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { previous.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func row(at indexPath: IndexPath) -> HomeRow? {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .ledger(let id), .hero(let id): rows.first { $0.id == id }
        default: nil
        }
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        row(at: indexPath) != nil || dataSource.itemIdentifier(for: indexPath) == .archivedToggle
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if dataSource.itemIdentifier(for: indexPath) == .archivedToggle {
            collectionView.deselectItem(at: indexPath, animated: false)
            showsArchived.toggle()
            reload()
            return
        }
        guard let row = row(at: indexPath) else { return }
        openLedger(row.ledger)
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let row = row(at: indexPath), !row.isReadOnly else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            var actions: [UIMenuElement] = []
            if row.ledger.archivedAt != nil {
                actions.append(UIAction(title: "重新打开", image: UIImage(systemName: "arrow.uturn.backward")) { [weak self] _ in self?.perform { try AppServices.store.unarchiveLedger(id: row.id) } })
            } else {
                actions.append(UIAction(title: "记一笔到这里", image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in self?.compose(in: row) })
                actions.append(UIAction(title: "标记为已完成", image: UIImage(systemName: "checkmark.seal")) { [weak self] _ in self?.confirmArchive(row) })
                actions.append(UIAction(title: "账本设置", image: UIImage(systemName: "gearshape")) { [weak self] _ in self?.navigationController?.pushViewController(LedgerSettingsViewController(ledgerId: row.id), animated: true) })
            }
            actions.append(UIMenu(options: .displayInline, children: [
                UIAction(title: "删除账本", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.confirmDelete(row) }
            ]))
            return UIMenu(children: actions)
        })
    }
}
