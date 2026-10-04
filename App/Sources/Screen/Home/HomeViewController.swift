import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

final class HomeViewController: UICollectionViewController {
    private enum Section: Hashable { case hero, trips, ledgers, archiveToggle, archived, empty }
    private enum Item: Hashable { case empty, hero(EntityID), tripPrompt, ledger(EntityID), archivedToggle }
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    var rows: [HomeRow] = []
    var targetChoice: HomeTarget?
    var targetChosenExplicitly = false
    let composer = ChatComposerView()
    let targetButton = UIButton(type: .system)
    let bottomBar = UIStackView()
    let recentChats = RecentChatsView(mode: .home)
    private let profileButton = UIButton(type: .custom)
    private var showsArchived = false
    private var brandTaps = 0
    private var lastBrandTap = Date.distantPast
    var restoringSince = Date.distantPast
    var restoring = RestoringModel()
    var restoringScreen: UIViewController?
    var emptyMode = HomeEmptyView.Mode.start {
        didSet {
            switch emptyMode {
            case .restoring where oldValue != .restoring: showRestoring(animated: oldValue == .offline)
            case .restored: restoring.done = true
            case .start, .offline: hideRestoring()
            default: break
            }
            bottomBar.isHidden = emptyMode != .start
            navigationItem.rightBarButtonItems?.first { $0.accessibilityIdentifier == "home-add" }?.isHidden = emptyMode != .start
            reload()
        }
    }
    private var active: [HomeRow] { rows.filter { $0.ledger.archivedAt == nil } }
    private var open: Set<EntityID> { Set(active.filter(\.open).map(\.id)) }
    private var writable: Set<EntityID> { Set(active.filter { !$0.isReadOnly }.map(\.id)) }
    private var activity: [EntityID: Date] {
        Dictionary(uniqueKeysWithValues: active.compactMap { row in row.lastActivity.map { (row.id, $0) } })
    }
    private var lastOpened: EntityID? { UserDefaults.standard.string(forKey: "lastOpenedLedger").flatMap(EntityID.init) }
    var choosable: [HomeRow] {
        let ledgers = HomePicker.choosable(active.map(\.ledger), writable: writable, open: open, activity: activity, now: Date())
        let target = target
        let rows = ledgers.compactMap { ledger in active.first { $0.id == ledger.id } }
        guard let target, !rows.contains(where: { $0.id == target.id }) else { return rows }
        return rows + [target]
    }
    var target: HomeRow? {
        HomePicker.target(targetChoice, ledgers: active.map(\.ledger), writable: writable, open: open, lastOpened: lastOpened,
                          activity: activity, now: Date())
            .flatMap { ledger in active.first { $0.id == ledger.id } }
    }
    var hero: HomeRow? {
        HomePicker.featured(active.map(\.ledger), open: open, lastOpened: lastOpened, activity: activity, now: Date())
            .flatMap { featured in active.first { $0.id == featured.id } }
    }
    private var observation: AnyDatabaseCancellable?
    private var observedDay: Date?
    private var clockTimer: Timer?
    private var profileObservation: AnyDatabaseCancellable?

    init() {
        super.init(collectionViewLayout: UICollectionViewFlowLayout())
        clearsSelectionOnViewWillAppear = true
        title = String(localized: "Ledgers")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.titleView = UIView()
        let mark = BrandMark()
        mark.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(brandTapped)))
        let brand = UIBarButtonItem(customView: mark)
        brand.hidesSharedBackground = true
        navigationItem.leftBarButtonItem = brand
        let newTrip = UIAction(title: String(localized: "New Trip"), image: MusubiIcon.uiImage(for: "airplane")) { [weak self] _ in self?.create(.trip) }
        newTrip.accessibilityIdentifier = "home-new-trip"
        let newLedger = UIAction(title: String(localized: "New Ledger"), image: MusubiIcon.uiImage(for: "book.closed")) { [weak self] _ in self?.create(.ledger) }
        newLedger.accessibilityIdentifier = "home-new-ledger"
        let joinNearby = UIAction(title: String(localized: "Join a Nearby Trip or Ledger"), image: MusubiIcon.uiImage(for: "person.2.wave.2")) { [weak self] _ in
            self?.navigationController?.pushViewController(JoinNearbyViewController(), animated: true)
        }
        joinNearby.accessibilityIdentifier = "home-join-nearby"
        let add = UIBarButtonItem(image: UIImage(systemName: "plus"), menu: UIMenu(children: DeveloperMode.isSandbox ? [newTrip, newLedger] : [newTrip, newLedger, joinNearby]))
        add.accessibilityLabel = String(localized: "Add")
        add.accessibilityIdentifier = "home-add"
        profileButton.accessibilityLabel = String(localized: "Profile")
        profileButton.addAction(UIAction { [weak self] _ in self?.presentSettings() }, for: .primaryActionTriggered)
        profileButton.accessibilityIdentifier = "home-profile"
        let profile = UIBarButtonItem(customView: profileButton)
        navigationItem.rightBarButtonItems = [profile, .fixedSpace(0), add]
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshProfile()
            self.updateComposer()
        }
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
        recentChats.observe()
        refreshForClock()
    }

    @objc func refreshForClock() {
        if let observedDay, observedDay != Calendar.current.startOfDay(for: Date()) { observeRows() }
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
        observeRows()
        let actorId = AppServices.actorId
        profileObservation = ValueObservation.tracking { try Profile.fetchOne($0, key: actorId) }.start(
            in: AppServices.store.writer, scheduling: .immediate, onError: { _ in }, onChange: { [weak self] _ in self?.refreshProfile() })
    }

    private func observeRows() {
        let actorId = AppServices.actorId
        observedDay = Calendar.current.startOfDay(for: Date())
        observation = ValueObservation.tracking { try HomeRow.fetchAll($0, actorId: actorId) }.start(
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
        do { try AppServices.store.requireLedgerSlot() }
        catch { showError(error); return }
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

    func openLedger(_ ledger: Ledger, opensSettlement: Bool = false) {
        UserDefaults.standard.set(ledger.id.description, forKey: "lastOpenedLedger")
        navigationController?.pushViewController(LedgerViewController(ledger: ledger, opensSettlement: opensSettlement), animated: true)
    }

    func askWhereTo() {
        targetChoice = .newTrip
        targetChosenExplicitly = true
        updateComposer()
        composer.focusInput(true)
    }

    private func addDaily() {
        let name = (try? AppServices.store.profile()?.displayName) ?? ""
        guard !name.isEmpty else { return FirstLaunch.presentWelcome(over: navigationController ?? self) }
        perform { _ = try AppServices.store.createDaily(myName: name) }
    }

    func showError(_ error: Error, offersAISettings: Bool = false) {
        if showLedgerLimit(error) { return }
        let alert = UIAlertController(title: String(localized: "Couldn't finish"), message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        if offersAISettings { alert.addLocalAISettings(from: self) }
        present(alert, animated: true)
    }

    @objc private func brandTapped() {
        guard DeveloperMode.isAvailable else { return }
        let now = Date()
        brandTaps = now.timeIntervalSince(lastBrandTap) < 1 ? brandTaps + 1 : 1
        lastBrandTap = now
        guard brandTaps == 5 else { return }
        brandTaps = 0
        if !DeveloperMode.isEnabled {
            DeveloperMode.enable()
            Toast.show(String(localized: "Developer mode on"), style: .success)
        }
        navigationController?.pushViewController(DeveloperViewController(), animated: true)
    }

    private func presentSettings() {
        present(UINavigationController(rootViewController: AgentSettingsViewController()), animated: true)
    }

    private func refreshProfile() {
        let profile = try? AppServices.store.profile()
        let name = profile?.displayName.isEmpty == false ? profile!.displayName : String(localized: "Me")
        profileButton.showProfile(name: name, avatar: profile?.avatar)
        profileButton.accessibilityValue = name
    }

    private func render(_ rows: [HomeRow]) {
        self.rows = rows
        if !rows.isEmpty {
            FirstLaunch.done = true
            leaveRestoring()
        }
        refreshForClock()
    }

    private func confirmArchive(_ row: HomeRow) {
        let archive = { [weak self] in
            guard let self, perform({ try AppServices.store.archiveLedger(id: row.id) }) else { return }
            Toast.show(String(localized: "“\(row.ledger.name)” is done")) {
                try AppServices.store.unarchiveLedger(id: row.id)
            }
        }
        guard row.tone != .neutral else { return archive() }
        let alert = UIAlertController(title: String(localized: "There are unsettled balances"), message: String(localized: "“\(row.ledger.name)” isn't settled up: \(row.status). Mark it as done anyway?"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Mark as Done"), style: .default) { _ in archive() })
        present(alert, animated: true)
    }

    private func confirmDelete(_ row: HomeRow) {
        let sheet = UIAlertController(title: String(localized: "Delete “\(row.ledger.name)”?"), message: row.ledger.isTrip ? String(localized: "The trip and its \(row.expenseCount) expenses will be removed. You can undo this.") : String(localized: "The ledger and its \(row.expenseCount) expenses will be removed. You can undo this."), preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: row.ledger.isTrip ? String(localized: "Delete Trip") : String(localized: "Delete Ledger"), style: .destructive) { [weak self] _ in
            guard let self, perform({ try AppServices.store.deleteLedger(id: row.id) }) else { return }
            Toast.show(String(localized: "Deleted “\(row.ledger.name)”")) {
                try AppServices.store.restoreLedger(id: row.id)
            }
        })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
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
            let delete = UIContextualAction(style: .destructive, title: String(localized: "Delete")) { [weak self] _, _, done in
                self?.confirmDelete(row)
                done(false)
            }
            let archived = row.ledger.archivedAt != nil
            let archive = UIContextualAction(style: .normal, title: archived ? String(localized: "Reopen") : String(localized: "Done")) { [weak self] _, _, done in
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
            if kind == .archived { layout.contentInsets.top = 0 }
            guard kind == .hero || kind == .empty || kind == .archiveToggle else { return layout }
            let unclipped = NSCollectionLayoutSection.unclippedList(placedLike: layout, environment: environment)
            if kind == .hero { unclipped.contentInsets.top = Spacing.xs }
            return unclipped
        }
        collectionView.backgroundColor = .clear
        collectionView.keyboardDismissMode = .interactive
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in
            cell.configurationUpdateHandler = nil
            switch item {
            case .empty:
                let hasArchived = rows.contains { $0.ledger.archivedAt != nil }
                cell.contentConfiguration = UIHostingConfiguration {
                    HomeEmptyView(mode: emptyMode, hasArchived: hasArchived,
                                  onAsk: { [weak self] in self?.askWhereTo() },
                                  onManual: { [weak self] in self?.create(.trip) },
                                  onDaily: { [weak self] in self?.addDaily() },
                                  onRetry: { [weak self] in self.map(FirstLaunch.restore) },
                                  onStartLocally: { [weak self] in self.map(FirstLaunch.startLocally) })
                }.margins(.all, 0)
                cell.backgroundConfiguration = .clear()
                return
            case .hero(let id):
                guard let row = rows.first(where: { $0.id == id }) else { return }
                let now = Date()
                let returned = HomePicker.isReturned(row.ledger, open: row.open ? [row.id] : [], now: now)
                cell.directionalLayoutMargins = .zero
                cell.contentConfiguration = HomeHeroView.Configuration(
                    row: row, day: TripDay(startsOn: row.ledger.startsOn, endsOn: row.ledger.endsOn, on: now),
                    stage: TripStage(ledger: row.ledger, now: now), returned: returned,
                    next: TripProgress.nextPlan(row.plans, now: now, timeZone: HomePicker.zone(of: row.ledger)),
                    onScan: { [weak self] source in self?.scan(row.ledger, source: source) },
                    onWrite: { [weak self] in self?.writeManually(in: row.ledger) },
                    onOpen: { [weak self] in self?.openLedger(row.ledger) },
                    onSettle: { [weak self] in self?.openLedger(row.ledger, opensSettlement: true) },
                    onFinish: { [weak self] in self?.confirmArchive(row) },
                    onNavigate: { [weak self] plan in self?.navigate(to: plan) })
                cell.backgroundConfiguration = .clear()
                return
            case .tripPrompt:
                cell.contentConfiguration = UIHostingConfiguration {
                    HomeTripPrompt(onAsk: { [weak self] in self?.askWhereTo() }, onManual: { [weak self] in self?.create(.trip) })
                }.margins(.all, 0)
                cell.backgroundConfiguration = .clear()
                return
            case .archivedToggle:
                let count = rows.count { $0.ledger.archivedAt != nil }
                let open = showsArchived
                cell.contentConfiguration = UIHostingConfiguration {
                    HStack(spacing: Spacing.s) {
                        Text("Done · \(count)").font(.subheadline).foregroundStyle(.secondary)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(open ? 0 : -90))
                        Spacer()
                        SettledStamp(size: 28)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Done \(count)")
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
            let title = dataSource.sectionIdentifier(for: indexPath.section) != .trips ? String(localized: "Ledgers") : hero?.ledger.isTrip == true ? String(localized: "Other Trips") : String(localized: "Trips")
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
        if emptyMode == .restored {
            snapshot.appendSections([.empty])
            snapshot.appendItems([.empty])
            snapshot.reconfigureItems(dataSource.snapshot().itemIdentifiers.filter { $0 == .empty })
            return dataSource.apply(snapshot, animatingDifferences: false)
        }
        let hero = hero
        let now = Date()
        let trips = HomePicker.otherTrips(active.map(\.ledger), featured: hero?.ledger, now: now)
        if let hero {
            snapshot.appendSections([.hero])
            snapshot.appendItems([.hero(hero.id)], toSection: .hero)
            if !hero.ledger.isTrip { snapshot.appendItems([.tripPrompt], toSection: .hero) }
        }
        if !trips.isEmpty {
            snapshot.appendSections([.trips])
            snapshot.appendItems(trips.map { .ledger($0.id) }, toSection: .trips)
        }
        let ledgers = active.filter { $0.id != hero?.id && TripStage(ledger: $0.ledger, now: now) == nil }
        if !ledgers.isEmpty {
            snapshot.appendSections([.ledgers])
            snapshot.appendItems(ledgers.map { .ledger($0.id) }, toSection: .ledgers)
        }
        if active.isEmpty {
            snapshot.appendSections([.empty])
            snapshot.appendItems([.empty])
        }
        let archived = rows.filter { $0.ledger.archivedAt != nil }
        if !archived.isEmpty {
            snapshot.appendSections([.archiveToggle])
            snapshot.appendItems([.archivedToggle], toSection: .archiveToggle)
            if showsArchived {
                snapshot.appendSections([.archived])
                snapshot.appendItems(archived.map { .ledger($0.id) }, toSection: .archived)
            }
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
                actions.append(UIAction(title: String(localized: "Reopen"), image: UIImage(systemName: "arrow.uturn.backward")) { [weak self] _ in self?.perform { try AppServices.store.unarchiveLedger(id: row.id) } })
            } else {
                actions.append(UIAction(title: String(localized: "Add Expense"), image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in self?.writeManually(in: row.ledger) })
                actions.append(UIAction(title: String(localized: "Mark as Done"), image: UIImage(systemName: "checkmark.seal")) { [weak self] _ in self?.confirmArchive(row) })
                actions.append(UIAction(title: row.ledger.isTrip ? String(localized: "Trip Settings") : String(localized: "Ledger Settings"), image: UIImage(systemName: "gearshape")) { [weak self] _ in self?.navigationController?.pushViewController(LedgerSettingsViewController(ledgerId: row.id), animated: true) })
            }
            actions.append(UIMenu(options: .displayInline, children: [
                UIAction(title: row.ledger.isTrip ? String(localized: "Delete Trip") : String(localized: "Delete Ledger"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.confirmDelete(row) }
            ]))
            return UIMenu(children: actions)
        })
    }
}
