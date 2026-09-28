import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

final class LedgerListViewController: UICollectionViewController {
    private enum Section: Hashable { case active, archived }
    private enum Item: Hashable { case empty, ledger(EntityID) }
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var rows: [LedgerHomeRow] = []
    private var targetId: EntityID?
    private var composing = false
    private let composer = ChatComposerView()
    private let targetButton = UIButton(type: .system)
    private let targetRow = UIView()
    private let bottomBar = UIStackView()
    private var active: [LedgerHomeRow] { rows.filter { $0.ledger.archivedAt == nil && !$0.isReadOnly } }
    private var target: LedgerHomeRow? {
        active.first { $0.id == targetId }
            ?? active.first { $0.id.description == UserDefaults.standard.string(forKey: "lastOpenedLedger") }
            ?? active.first
    }
    private var observation: AnyDatabaseCancellable?

    init() {
        super.init(collectionViewLayout: UICollectionViewFlowLayout())
        clearsSelectionOnViewWillAppear = true
        title = "账本"
        navigationItem.largeTitleDisplayMode = .always
        let settings = UIBarButtonItem(image: UIImage(systemName: "gearshape"), primaryAction: UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(AgentSettingsViewController(), animated: true)
        })
        settings.accessibilityLabel = "AI 设置"
        let create = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in self?.createLedger() })
        create.accessibilityLabel = "新建账本"
        let join = UIBarButtonItem(image: UIImage(systemName: "person.2.wave.2"), primaryAction: UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(JoinNearbyViewController(), animated: true)
        })
        join.accessibilityLabel = "加入附近的账本"
        navigationItem.rightBarButtonItems = [create, join, settings]
        #if DEBUG
        let debug = UIBarButtonItem(image: UIImage(systemName: "ladybug"), primaryAction: UIAction { [weak self] _ in
            self?.navigationController?.pushViewController(DebugViewController(), animated: true)
        })
        debug.accessibilityIdentifier = "debug-open"
        debug.accessibilityLabel = "Debug"
        navigationItem.leftBarButtonItem = debug
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func loadView() {
        super.loadView()
        let list = collectionView!
        view = UIView()
        view.backgroundColor = .pageBackground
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
        observation = ValueObservation.tracking { db in
            try Ledger.filter(Column("deletedAt") == nil).order(Column("createdAt").desc).fetchAll(db).map { ledger -> LedgerHomeRow in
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
                let activity = try Row.fetchOne(db, sql: """
                        SELECT COUNT(*) AS count, MIN(occurredAt) AS first, MAX(COALESCE(endsAt, occurredAt)) AS last, MAX(createdAt) AS touched
                        FROM expense WHERE ledgerId = ? AND deletedAt IS NULL
                        """, arguments: [ledger.id.description])
                return LedgerHomeRow(
                    ledger: ledger,
                    members: try Participant.filter(Column("ledgerId") == ledger.id.description && Column("deletedAt") == nil).fetchCount(db),
                    total: Money(minor: stats.categories.reduce(0) { $0 + $1.total.minor }, currency: stats.currency),
                    status: status, tone: tone,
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
                self?.navigationController?.pushViewController(AgentSettingsViewController(), animated: true)
            })
        }
        present(alert, animated: true)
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
        configuration.headerMode = .supplementary
        configuration.backgroundColor = .pageBackground
        configuration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self, let row = row(at: indexPath), !row.isReadOnly else { return nil }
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
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout.list(using: configuration)
        collectionView.backgroundColor = .pageBackground
        collectionView.keyboardDismissMode = .interactive
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in
            cell.configurationUpdateHandler = nil
            guard case .ledger(let id) = item else {
                cell.contentConfiguration = UIHostingConfiguration {
                    LedgerHomeEmptyView { [weak self] in self?.createLedger() }
                }.margins(.all, 0)
                cell.backgroundConfiguration = .clear()
                return
            }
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
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [unowned self] cell, _, indexPath in
            var configuration = UIListContentConfiguration.groupedHeader()
            configuration.text = rows.isEmpty ? nil : dataSource.sectionIdentifier(for: indexPath.section) == .active ? "进行中" : "已完成"
            cell.contentConfiguration = configuration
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
        for section in [Section.active, .archived] {
            let rows = self.rows.filter { ($0.ledger.archivedAt != nil) == (section == .archived) }
            guard !rows.isEmpty else { continue }
            snapshot.appendSections([section])
            snapshot.appendItems(rows.map { .ledger($0.id) }, toSection: section)
        }
        if rows.isEmpty {
            snapshot.appendSections([.active])
            snapshot.appendItems([.empty])
        }
        let previous = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { previous.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func row(at indexPath: IndexPath) -> LedgerHomeRow? {
        guard case .ledger(let id) = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return rows.first { $0.id == id }
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        row(at: indexPath) != nil
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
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
                showError(error, offerSettings: !AgentSettings.load().isConfigured)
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

    func scan(_ ledger: Ledger, source: ReceiptSource) {
        composer.focusInput(false)
        UserDefaults.standard.set(ledger.id.description, forKey: "lastOpenedLedger")
        navigationController?.pushViewController(ActivityViewController(ledger: ledger, receiptSource: source), animated: true)
    }
}
