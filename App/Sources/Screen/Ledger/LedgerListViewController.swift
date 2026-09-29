import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

final class LedgerListViewController: UICollectionViewController {
    private enum Section: Hashable { case hero, active, archived }
    private enum Item: Hashable { case empty, hero(EntityID), ledger(EntityID), archivedToggle }
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var rows: [LedgerHomeRow] = []
    private var targetId: EntityID?
    private var composing = false
    private let composer = ChatComposerView()
    private let targetButton = UIButton(type: .system)
    private let targetRow = UIView()
    private let bottomBar = UIStackView()
    private let profileButton = UIButton(type: .custom)
    private var showsArchived = false
    private var active: [LedgerHomeRow] { rows.filter { $0.ledger.archivedAt == nil && !$0.isReadOnly } }
    private var target: LedgerHomeRow? {
        active.first { $0.id == targetId }
            ?? active.first { $0.id.description == UserDefaults.standard.string(forKey: "lastOpenedLedger") }
            ?? active.first
    }
    private var hero: LedgerHomeRow? {
        active.first { TripDay(startsOn: $0.ledger.startsOn, endsOn: $0.ledger.endsOn, on: Date()) != nil }
            ?? active.first { $0.id.description == UserDefaults.standard.string(forKey: "lastOpenedLedger") }
            ?? active.first
    }
    private var observation: AnyDatabaseCancellable?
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
        let add = UIBarButtonItem(image: UIImage(systemName: "plus"), menu: UIMenu(children: [
            UIAction(title: "新建账本", image: UIImage(systemName: "book.closed")) { [weak self] _ in self?.createLedger() },
            UIAction(title: "加入附近的账本", image: UIImage(systemName: "person.2.wave.2")) { [weak self] _ in
                self?.navigationController?.pushViewController(JoinNearbyViewController(), animated: true)
            },
        ]))
        add.accessibilityLabel = "添加"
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
        updateComposer()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureCollectionView()
        configureComposer()
        let actorId = AppServices.actorId
        profileObservation = ValueObservation.tracking { try Profile.fetchOne($0, key: actorId.description) }.start(
            in: AppServices.store.writer, scheduling: .immediate, onError: { _ in }, onChange: { [weak self] _ in self?.refreshProfile() })
        observation = ValueObservation.tracking { db in
            let calendar = Calendar.current
            let dayStart = calendar.startOfDay(for: Date())
            let today = dayStart..<(calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400))
            return try Ledger.filter(Column("deletedAt") == nil).order(Column("createdAt").desc).fetchAll(db).map { ledger -> LedgerHomeRow in
                let stats = try LedgerStore.fetchStats(db, ledgerId: ledger.id)
                let settlement = try LedgerStore.fetchSettlement(db, ledgerId: ledger.id)
                let me = try Member.filter(Column("ledgerId") == ledger.id.description && Column("actorId") == actorId.description).fetchOne(db)?.participantId
                let net = settlement.rows.first { $0.participantId == me }?.net
                let incomplete = !stats.missingRates.isEmpty || !settlement.missingRates.isEmpty
                let status: String
                let tone: LedgerHomeRow.Tone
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
                return LedgerHomeRow(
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
                    isReadOnly: try LedgerStore.isLedgerReadOnly(db, ledgerId: ledger.id)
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

    private func createLedger() {
        let knowsMe = (try? AppServices.store.profile()) != nil
        let form = CreateLedgerView(knowsMe: knowsMe) { [weak self] input in
            let (ledger, _) = try AppServices.store.createLedger(
                name: input.name, type: input.cover ?? "trip", currency: input.currency, settlementCurrency: input.settlementCurrency, note: input.note,
                startsOn: input.startsOn, endsOn: input.endsOn, members: input.members, myName: input.myName)
            self?.dismiss(animated: true) { [weak self] in
                self?.openLedger(ledger)
            }
        }
        present(UIHostingController(rootView: form), animated: true)
    }

    private func openLedger(_ ledger: Ledger) {
        UserDefaults.standard.set(ledger.id.description, forKey: "lastOpenedLedger")
        navigationController?.pushViewController(ActivityViewController(ledger: ledger), animated: true)
    }

    private func showError(_ error: Error, offerSettings: Bool = false) {
        let alert = UIAlertController(title: "暂时无法完成", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        if offerSettings {
            alert.addAction(UIAlertAction(title: "去设置", style: .default) { [weak self] _ in
                self?.navigationController?.pushViewController(AISource.settingsController(), animated: true)
            })
        }
        present(alert, animated: true)
    }

    private func presentSettings() {
        present(UINavigationController(rootViewController: AgentSettingsViewController()), animated: true)
    }

    private func refreshProfile() {
        let profile = try? AppServices.store.profile()
        profileButton.showProfile(name: profile?.displayName.isEmpty == false ? profile!.displayName : "我", avatar: profile?.avatar)
    }

    private func render(_ rows: [LedgerHomeRow]) {
        self.rows = rows
        reload()
        updateComposer()
    }

    private func confirmArchive(_ row: LedgerHomeRow) {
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

    private func confirmDelete(_ row: LedgerHomeRow) {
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
            section.headerMode = kind == .active ? .supplementary : .none
            if kind != .active { section.showsSeparators = false }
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
                    LedgerHomeEmptyView { [weak self] in self?.createLedger() }
                }.margins(.all, 0)
                cell.backgroundConfiguration = .clear()
                return
            case .hero(let id):
                guard let row = rows.first(where: { $0.id == id }) else { return }
                cell.contentConfiguration = UIHostingConfiguration {
                    LedgerHeroView(row: row, day: TripDay(startsOn: row.ledger.startsOn, endsOn: row.ledger.endsOn, on: Date()),
                                   onScan: { [weak self] source in self?.scan(row.ledger, source: source) },
                                   onWrite: { [weak self] in self?.writeManually(in: row.ledger) })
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
                    LedgerHomeRowView(row: row)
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
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { cell, _, _ in
            cell.contentConfiguration = UIHostingConfiguration {
                HStack(spacing: Spacing.s) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Color.accentColor).frame(width: 7, height: 7).rotationEffect(.degrees(45))
                    Text("其他账本").font(.custom("Hiragino Mincho ProN", size: 16).weight(.heavy))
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
        let others = rows.filter { $0.ledger.archivedAt == nil && $0.id != hero?.id }
        if !others.isEmpty {
            snapshot.appendSections([.active])
            snapshot.appendItems(others.map { .ledger($0.id) }, toSection: .active)
        }
        let archived = rows.filter { $0.ledger.archivedAt != nil }
        if !archived.isEmpty {
            snapshot.appendSections([.archived])
            snapshot.appendItems([.archivedToggle] + (showsArchived ? archived.map { .ledger($0.id) } : []), toSection: .archived)
        }
        if rows.isEmpty, !snapshot.sectionIdentifiers.contains(.active) {
            snapshot.appendSections([.active])
            snapshot.appendItems([.empty])
        }
        let previous = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { previous.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func row(at indexPath: IndexPath) -> LedgerHomeRow? {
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

private extension LedgerListViewController {
    func configureComposer() {
        bottomBar.axis = .vertical
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addArrangedSubview(targetRow)
        bottomBar.addArrangedSubview(composer)
        targetRow.addSubview(targetButton)
        targetButton.translatesAutoresizingMaskIntoConstraints = false
        var configuration = UIButton.Configuration.glass()
        configuration.buttonSize = .small
        configuration.image = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))?
            .withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal)
        configuration.imagePlacement = .trailing
        configuration.imagePadding = 4
        targetButton.configuration = configuration
        targetButton.showsMenuAsPrimaryAction = true
        view.addSubview(bottomBar)
        NSLayoutConstraint.activate([
            targetRow.heightAnchor.constraint(equalToConstant: 44),
            targetButton.leadingAnchor.constraint(equalTo: targetRow.leadingAnchor, constant: Spacing.l),
            targetButton.centerYAnchor.constraint(equalTo: targetRow.centerYAnchor),
            targetButton.trailingAnchor.constraint(lessThanOrEqualTo: targetRow.trailingAnchor, constant: -Spacing.l),
            bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        bindComposer()
        updateComposer()
    }

    func bindComposer() {
        composing = false
        targetRow.isHidden = target == nil
        composer.placeholder = "说一笔消费…"
        composer.notice = nil
        composer.isEnabled = true
        composer.isStreaming = false
        composer.attachScrollEdge(to: collectionView)
        composer.onStop = nil
        composer.onNoticeTap = nil
        composer.onModelTap = nil
        composer.onFocusChange = { [weak self] focused in
            guard let self else { return }
            composing = focused
            targetRow.isHidden = focused || target == nil
            view.setNeedsLayout()
        }
        composer.onTextChange = { [weak self] text in
            guard let self, !text.isEmpty, targetId == nil else { return }
            targetId = target?.id
        }
        composer.onHeightChange = { [weak self] in self?.view.setNeedsLayout() }
        composer.onSend = { [weak self] text in
            guard let self, let navigationController else { return }
            let origin = composer.sendOrigin()
            do {
                let chat = try ChatViewController(scope: .home, defaultTargetId: target?.id, composer: composer)
                if let window = view.window {
                    let frame = composer.convert(composer.bounds, to: window)
                    window.addSubview(composer)
                    composer.translatesAutoresizingMaskIntoConstraints = true
                    composer.frame = frame
                }
                try chat.startMessage(text.trimmingCharacters(in: .whitespacesAndNewlines), origin: origin)
                composer.clear()
                navigationController.pushViewController(chat, animated: false)
            } catch {
                reclaimComposer()
                showError(error, offerSettings: AISource.unavailableReason != nil)
            }
        }
    }

    func reclaimComposer() {
        guard composer.superview !== bottomBar else { return }
        bottomBar.addArrangedSubview(composer)
        bindComposer()
        updateComposer()
    }

    func updateComposer() {
        guard isViewLoaded else { return }
        let target = target
        targetButton.configuration?.attributedTitle = target.map {
            var prefix = AttributedString("记到 ")
            prefix.font = .systemFont(ofSize: 15)
            prefix.foregroundColor = .secondaryLabel
            var name = AttributedString($0.ledger.name)
            name.font = .systemFont(ofSize: 15, weight: .medium)
            name.foregroundColor = .label
            return prefix + name
        }
        targetButton.accessibilityLabel = target.map { "记到 \($0.ledger.name)" }
        let menu = UIMenu(children: active.map { row in
            UIAction(title: row.ledger.name, state: row.id == target?.id ? .on : .off) { [weak self] _ in
                self?.targetId = row.id
                self?.updateComposer()
            }
        })
        targetButton.menu = menu
        composer.targetMenu = menu
        composer.modelTitle = target?.ledger.name ?? ""
        composer.showsAttachments = target != nil
        if target == nil { targetRow.isHidden = true }
        else if !composing { targetRow.isHidden = false }
        composer.attachmentMenu = target.map { row in
            UIMenu(children: [
                UIAction(title: "拍照", image: UIImage(systemName: "camera")) { [weak self] _ in self?.scan(row.ledger, source: .camera) },
                UIAction(title: "照片图库", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.scan(row.ledger, source: .library) },
            ])
        }
    }

    func compose(in row: LedgerHomeRow) {
        targetId = row.id
        updateComposer()
        composer.focusInput(true)
    }

    func writeManually(in ledger: Ledger) {
        composer.focusInput(false)
        ExpenseForm.present(from: self, ledger: ledger)
    }

    func scan(_ ledger: Ledger, source: ReceiptSource) {
        composer.focusInput(false)
        UserDefaults.standard.set(ledger.id.description, forKey: "lastOpenedLedger")
        navigationController?.pushViewController(ActivityViewController(ledger: ledger, receiptSource: source), animated: true)
    }
}
