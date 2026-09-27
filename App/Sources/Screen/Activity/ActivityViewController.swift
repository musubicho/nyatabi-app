import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

final class ActivityViewController: UIViewController {
    private enum Section: Hashable {
        case summary
        case day(DateComponents)
    }

    fileprivate enum Item: Hashable {
        case balance
        case expense(UUID)
        case transfer(UUID)
    }

    private var receiptSource: ReceiptSource?
    private let ledger: Ledger
    private var total = Money(minor: 0, currency: "CNY")
    private var missingRates: [String] = []
    private var settlementHost: UIHostingController<AnyView>?
    private var rows: [UUID: ActivityRow] = [:]
    private var settlement = Settlement(currency: "", rows: [], missingRates: [])
    private var myParticipantId: UUID?
    private var observations: [AnyDatabaseCancellable] = []
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let bottomBar = ChatComposerView()

    init(ledger: Ledger, receiptSource: ReceiptSource? = nil) {
        self.receiptSource = receiptSource
        self.ledger = ledger
        super.init(nibName: nil, bundle: nil)
        navigationItem.largeTitleDisplayMode = .never
        title = ledger.name
        navigationItem.rightBarButtonItems = [UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIAction(title: "统计", image: UIImage(systemName: "chart.pie")) { [weak self] _ in
                self?.navigationController?.pushViewController(LedgerStatsViewController(ledgerId: ledger.id), animated: true)
            },
            UIAction(title: "账本设置", image: UIImage(systemName: "gearshape")) { [weak self] _ in
                self?.navigationController?.pushViewController(LedgerSettingsViewController(ledgerId: ledger.id), animated: true)
            },
        ])), UIBarButtonItem(image: UIImage(systemName: "map"), primaryAction: UIAction { [weak self] _ in self?.openMap() })]
        navigationItem.rightBarButtonItems?.last?.accessibilityLabel = "消费地图"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureCollectionView()
        configureDataSource()
        loadMyParticipant()
        observe()

    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let source = receiptSource {
            receiptSource = nil
            scanReceipt(source: source)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if bottomBar.superview !== view { configureBottomBar() }
        for indexPath in collectionView.indexPathsForSelectedItems ?? [] {
            collectionView.deselectItem(at: indexPath, animated: animated)
        }
    }

    private func configureCollectionView() {
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.headerMode = .supplementary
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self, case .transfer(let id) = dataSource.itemIdentifier(for: indexPath) else { return nil }
            return UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: "删除") { _, _, done in
                do { try AppServices.store.deleteTransfer(id: id); done(true) } catch { done(false) }
            }])
        }
        let layout = UICollectionViewCompositionalLayout.list(using: config)
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.delegate = self
        collectionView.keyboardDismissMode = .interactive
        view.addSubview(collectionView)

        configureBottomBar()
        collectionView.contentInset.bottom = 72
        collectionView.verticalScrollIndicatorInsets.bottom = 72
    }

    private func openMap(placeId: UUID? = nil) {
        navigationController?.pushViewController(LedgerMapViewController(ledgerId: ledger.id, initialPlaceId: placeId), animated: true)
    }

    private var settlementView: AnyView {
        AnyView(NavigationStack {
            List {
                BalanceCardView(settlement: settlement, myParticipantId: myParticipantId) { [weak self] transfer in
                    self?.confirmSettle(transfer)
                }
            }
            .navigationTitle("分账")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("完成") { [weak self] in self?.dismiss(animated: true) }
            } }
        })
    }

    private func showSettlement() {
        let host = UIHostingController(rootView: settlementView)
        host.sheetPresentationController?.detents = [.medium(), .large()]
        settlementHost = host
        present(host, animated: true)
    }

    @discardableResult
    func openChat() -> ChatViewController? {
        guard let chat = try? ChatViewController(ledger: ledger) else { return nil }
        navigationController?.pushViewController(chat, animated: true)
        return chat
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let inset = max(0, view.bounds.maxY - bottomBar.frame.minY - view.safeAreaInsets.bottom) + 8
        if collectionView.contentInset.bottom != inset {
            collectionView.contentInset.bottom = inset
            collectionView.verticalScrollIndicatorInsets.bottom = inset
        }
    }

    private func configureBottomBar() {
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        if bottomBar.superview !== view {
            view.addSubview(bottomBar)
            NSLayoutConstraint.activate([
                bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                bottomBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            ])
        }
        bottomBar.attachScrollEdge(to: collectionView)
        bottomBar.placeholder = "说一笔消费…"
        bottomBar.modelTitle = ledger.name
        bottomBar.notice = nil
        bottomBar.isEnabled = true
        bottomBar.isStreaming = false
        bottomBar.onHeightChange = { [weak self] in self?.view.setNeedsLayout() }
        bottomBar.onModelTap = { [weak self] in self?.openChat() }
        bottomBar.attachmentMenu = UIMenu(children: [
            UIAction(title: "手动记一笔", image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
                guard let self else { return }
                ExpenseForm.present(from: self, ledger: ledger)
            },
            UIAction(title: "拍照", image: UIImage(systemName: "camera")) { [weak self] _ in self?.scanReceipt(source: .camera) },
            UIAction(title: "照片图库", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.scanReceipt(source: .library) },
            UIAction(title: "聊天记录", image: UIImage(systemName: "bubble.left.and.bubble.right")) { [weak self] _ in self?.openChat() },
        ])
        bottomBar.onSend = { [weak self] text in
            guard let self, let navigationController else { return }
            let origin = bottomBar.sendOrigin()
            do {
                let chat = try ChatViewController(ledger: ledger, composer: bottomBar)
                if let window = view.window {
                    let frame = bottomBar.convert(bottomBar.bounds, to: window)
                    window.addSubview(bottomBar)
                    bottomBar.translatesAutoresizingMaskIntoConstraints = true
                    bottomBar.frame = frame
                }
                try chat.startMessage(text, origin: origin)
                bottomBar.clear()
                // The composer stays in place; the text flight is the page transition.
                navigationController.pushViewController(chat, animated: false)
            } catch {
                configureBottomBar()
                let alert = UIAlertController(title: "发送失败", message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "好", style: .cancel))
                if !AgentSettings.load().isConfigured {
                    alert.addAction(UIAlertAction(title: "去设置", style: .default) { [weak self] _ in
                        self?.navigationController?.pushViewController(AgentSettingsViewController(), animated: true)
                    })
                }
                present(alert, animated: true)
            }
        }
    }

    private func configureDataSource() {
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in
            cell.backgroundConfiguration = .listCell()
            switch item {
            case .balance:
                cell.contentConfiguration = UIHostingConfiguration {
                    LedgerOverviewView(total: total, missingRates: missingRates, settlement: settlement, myParticipantId: myParticipantId) { [weak self] in self?.showSettlement() }
                }
                cell.backgroundConfiguration = .clear()
                cell.accessories = []
                return

            case .expense(let id):
                guard let row = rows[id] else { return }
                cell.contentConfiguration = UIHostingConfiguration { ExpenseRowView(row: row, onOpenPlace: { [weak self] id in self?.openMap(placeId: id) }) }
                cell.accessories = [.disclosureIndicator()]
            case .transfer(let id):
                guard let row = rows[id] else { return }
                cell.contentConfiguration = UIHostingConfiguration { ExpenseRowView(row: row, onOpenPlace: { [weak self] id in self?.openMap(placeId: id) }) }
                cell.accessories = []
            }
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [unowned self] view, _, indexPath in
            guard case .day(let day) = dataSource.sectionIdentifier(for: indexPath.section) else {
                view.contentConfiguration = nil
                return
            }
            view.contentConfiguration = UIHostingConfiguration { DayHeaderView(day: day, rows: rows.values.filter { $0.day == day }) }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: item)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func loadMyParticipant() {
        let store = AppServices.store
        myParticipantId = try? store.writer.read { db in
            try Member.filter(Column("ledgerId") == ledger.id.uuidString && Column("actorId") == store.actorId.uuidString)
                .fetchOne(db)?.participantId
        }
    }

    private func observe() {
        let store = AppServices.store
        observations.append(store.observeStats(ledgerId: ledger.id).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] stats in
            self?.total = Money(minor: stats.categories.reduce(0) { $0 + $1.total.minor }, currency: stats.currency)
            self?.missingRates = stats.missingRates
            self?.reloadBalance()
        })
        observations.append(store.observeActivity(ledgerId: ledger.id).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] rows in
            self?.rows = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            self?.applySnapshot(rows)
        })
        observations.append(store.observeSettlement(ledgerId: ledger.id).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] settlement in
            self?.settlement = settlement
            self?.reloadBalance()
        })
    }

    private func applySnapshot(_ rows: [ActivityRow]) {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.summary])
        snapshot.appendItems([.balance], toSection: .summary)
        let grouped = Dictionary(grouping: rows) { $0.day }
        for day in grouped.keys.sorted(by: { ($0.year!, $0.month!, $0.day!) > ($1.year!, $1.month!, $1.day!) }) {
            snapshot.appendSections([.day(day)])
            snapshot.appendItems(grouped[day]!.map(\.item), toSection: .day(day))
        }
        let previousSections = Set(dataSource.snapshot().sectionIdentifiers)
        snapshot.reloadSections(snapshot.sectionIdentifiers.filter { previousSections.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: view.window != nil)
    }

    private func confirmSettle(_ transfer: PlannedTransfer) {
        let amount = Money(minor: transfer.minor, currency: settlement.currency)
        let alert = UIAlertController(
            title: "记录还款",
            message: "\(settlement.name(transfer.from)) 已转给 \(settlement.name(transfer.to)) \(amount.formatted)？",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "记录", style: .default) { [weak self] _ in
            guard let self else { return }
            do {
                try AppServices.store.recordTransfer(ledgerId: ledger.id, from: transfer.from, to: transfer.to, amount: amount)
            } catch {
                let failure = UIAlertController(title: "记录失败", message: error.localizedDescription, preferredStyle: .alert)
                failure.addAction(UIAlertAction(title: "好", style: .default))
                (presentedViewController ?? self).present(failure, animated: true)
            }
        })
        (presentedViewController ?? self).present(alert, animated: true)
    }

    private func reloadBalance() {
        settlementHost?.rootView = settlementView
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(.balance) != nil else { return }
        snapshot.reconfigureItems([.balance])
        dataSource.apply(snapshot, animatingDifferences: false)
    }
}

extension ActivityViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        if case .expense = dataSource.itemIdentifier(for: indexPath) { return true }
        return false
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard case .expense(let id) = dataSource.itemIdentifier(for: indexPath) else { return }
        navigationController?.pushViewController(ExpenseDetailViewController(expenseId: id, myParticipantId: myParticipantId), animated: true)
    }
}

private extension ActivityRow {
    var item: ActivityViewController.Item { kind == .transfer ? .transfer(id) : .expense(id) }

    var day: DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone) ?? .current
        return calendar.dateComponents([.year, .month, .day], from: occurredAt)
    }
}
