import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

final class LedgerViewController: UIViewController {
    enum Section: Hashable {
        case summary
        case checklist
        case day(DateComponents)
        case journeyDay(String)
        case journeyBlank(String)
        case ideas
    }

    enum Item: Hashable {
        case receipt(EntityID)
        case balance
        case filterSpacer
        case filterResult
        case empty
        case expense(EntityID)
        case transfer(EntityID)
        case plan(EntityID)
        case linked(EntityID)
        case night(EntityID, Int)
        case checkout(EntityID)
        case emptyDay(String)
        case blankRun(String)
        case checklist(TripChecklistItem)
        case idea(EntityID)
    }

    private var exportController: LedgerExportController?
    private var receipts: [ReceiptStatus] = []
    private var receiptSource: ReceiptSource?
    private var opensSettlement: Bool
    var receiptCaptureLocation: ReceiptCaptureLocation?
    private(set) var ledger: Ledger
    var plans: [EntityID: Plan] = [:]
    var places: [EntityID: Place] = [:]
    var journey: Journey?
    var didPositionJourney = false
    var journeyTarget: String?
    var expandedBlankRuns: Set<String> = []
    var claimedParticipantIds: Set<EntityID> = []
    var othersJoined = false
    var selectedMonth: LedgerMonth
    var statsObservation: AnyDatabaseCancellable?
    var total = Money(minor: 0, currency: "CNY")
    var missingRates: [String] = []
    private var settlementHost: UIHostingController<AnyView>?
    var rows: [EntityID: LedgerRow] = [:]
    private(set) var allRows: [LedgerRow] = []
    var filter = ExpenseFilter()
    var rates: [String: Decimal] = [:]
    private let filterBar = ExpenseFilterBar()
    private var settlement = Settlement(currency: "", rows: [], missingRates: [])
    var myParticipantId: EntityID?
    private(set) var participants: [Participant] = []
    var observations: [AnyDatabaseCancellable] = []
    var collectionView: UICollectionView!
    var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private(set) var isReadOnly = false
    private let bottomBar = ChatComposerView()
    private lazy var syncChrome = LedgerSyncChrome(controller: self, ledger: ledger, onReadOnly: { [weak self] readOnly in
        guard let self else { return }
        isReadOnly = readOnly
        bottomBar.isHidden = readOnly
        setNeedsUpdateProperties()
        configureNavigationMenu()
        settlementHost?.rootView = settlementView
    }) { [weak self] name in
        if let self { Toast.show("你以「\(name)」加入了「\(ledger.name)」") }
        self?.loadMyParticipant()
        self?.reloadBalance()
        self?.applyFilter(animated: false)
    }

    init(ledger: Ledger, receiptSource: ReceiptSource? = nil, opensSettlement: Bool = false) {
        self.receiptSource = receiptSource
        self.opensSettlement = opensSettlement
        self.ledger = ledger
        selectedMonth = LedgerMonth(Date(), in: HomePicker.zone(of: ledger))
        super.init(nibName: nil, bundle: nil)
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.backButtonTitle = ledger.name
        configureNavigationMenu()
    }

    private func configureNavigationMenu() {
        let ledger = self.ledger
        navigationItem.rightBarButtonItems = [UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIAction(title: "导出表格", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in self?.exportLedger(to: .share) },
            UIAction(title: "另存为…", image: UIImage(systemName: "folder")) { [weak self] _ in self?.exportLedger(to: .files) },
            UIAction(title: "统计", image: UIImage(systemName: "chart.pie")) { [weak self] _ in self?.openStats() },
            UIAction(title: "邀请", image: MusubiIcon.uiImage(for: "person.badge.plus"), attributes: isReadOnly ? .disabled : []) { [weak self] _ in
                self?.navigationController?.pushViewController(InviteViewController(ledger: ledger), animated: true)
            },
            UIAction(title: ledger.noun + "设置", image: UIImage(systemName: "gearshape"), attributes: isReadOnly ? .disabled : []) { [weak self] _ in
                self?.navigationController?.pushViewController(LedgerSettingsViewController(ledgerId: ledger.id), animated: true)
            },
        ]))]
        navigationItem.rightBarButtonItems?.first?.accessibilityLabel = "更多"
    }

    override func updateProperties() {
        super.updateProperties()
        guard bottomBar.superview === view else { return }
        let needsSignIn = AISource.needsSignIn && !isReadOnly
        bottomBar.notice = needsSignIn ? AISource.signInNotice : nil
        bottomBar.noticeAction = needsSignIn ? "登录" : nil
    }

    func ledgerDidChange(to fresh: Ledger) {
        guard fresh != ledger else { return }
        ledger = fresh
        navigationItem.backButtonTitle = ledger.name
        configureNavigationMenu()
        if bottomBar.superview === view {
            bottomBar.placeholder = ChatScope.ledger(ledger).placeholder
            bottomBar.modelTitle = ledger.name
        }
        setNeedsUpdateProperties()
        observeStats()
    }

    private func writeExpense() {
        guard !isReadOnly else { return }
        ExpenseForm.present(from: self, ledger: ledger)
    }

    private var headerCard: LedgerHeaderCard {
        LedgerHeaderCard(
            ledger: ledger, plans: Array(plans.values), participants: participants, total: total, missingRates: missingRates,
            expenseCount: allRows.count(where: { $0.kind == .expense }), settlement: settlement, myParticipantId: myParticipantId,
            isReadOnly: isReadOnly, month: monthStat,
            onSettlement: { [weak self] in self?.showSettlement() },
            onStats: { [weak self] in self?.openStats() },
            onMap: { [weak self] in self?.openMap() },
            onWrite: { [weak self] in self?.writeExpense() },
            onMonth: { [weak self] in self?.moveMonth(by: $0) }
        )
    }

    private func updateNavigationTitle() {
        guard isViewLoaded, let indexPath = dataSource.indexPath(for: .balance) else { return }
        let visibleTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        let cardBottom = collectionView.layoutAttributesForItem(at: indexPath)?.frame.maxY ?? 0
        let scrolledPast = visibleTop > cardBottom - 40
        navigationItem.title = scrolledPast ? ledger.name : nil
        navigationItem.subtitle = scrolledPast ? headerCard.navigationSubtitle : nil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureCollectionView()
        configureDataSource()
        loadMyParticipant()
        observe()
        syncChrome.attach()

    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        positionJourneyOnce()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        syncChrome.claimIfNeeded()
        if let source = receiptSource {
            receiptSource = nil
            scanReceipt(source: source)
        }
        if opensSettlement {
            opensSettlement = false
            showSettlement()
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
        config.headerTopPadding = 0
        config.backgroundColor = .pageBackground
        config.itemSeparatorHandler = { indexPath, separator in
            guard indexPath.section == 0 else { return separator }
            var hidden = separator
            hidden.topSeparatorVisibility = .hidden
            hidden.bottomSeparatorVisibility = .hidden
            return hidden
        }
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self, !isReadOnly else { return nil }
            switch dataSource.itemIdentifier(for: indexPath) {
            case .expense(let id), .linked(let id): return expenseSwipeActions(id: id)
            case .plan(let id), .idea(let id): return planSwipeActions(id: id)
            case .transfer(let id):
                return UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: "删除") { _, _, done in
                    do { try AppServices.store.deleteTransfer(id: id); done(true) } catch { done(false) }
                }])
            default: return nil
            }
        }
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            var sectionConfig = config
            let blank = if case .journeyBlank = self?.dataSource?.sectionIdentifier(for: index) { true } else { false }
            if index == 0 || blank { sectionConfig.headerMode = .none }
            let section = NSCollectionLayoutSection.list(using: sectionConfig, layoutEnvironment: environment)
            section.contentInsets.top = index == 0 ? Spacing.s : blank ? Spacing.m : 0
            section.contentInsets.bottom = index == 0 ? 0 : Spacing.xs
            return section
        }
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .pageBackground
        collectionView.delegate = self
        collectionView.keyboardDismissMode = .interactive
        view.addSubview(collectionView)

        filterBar.onChange = { [weak self] filter in
            self?.filter = filter
            self?.applyFilter(animated: false)
        }
        collectionView.addSubview(filterBar)

        configureBottomBar()
        collectionView.contentInset.bottom = 72
        collectionView.verticalScrollIndicatorInsets.bottom = 72
    }

    private func exportLedger(to destination: LedgerExportController.Destination) {
        guard AISource.current != .local else { return startExport(to: destination) }
        guard AccountModel.shared.isSignedIn else {
            let alert = UIAlertController(title: "导出是 Musubicho Pro 功能", message: "登录 Musubicho 并订阅 Pro 后即可导出 Excel 账单。", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "取消", style: .cancel))
            alert.addAction(UIAlertAction(title: "去登录", style: .default) { [weak self] _ in
                self?.navigationController?.pushViewController(AgentSettingsViewController(), animated: true)
            })
            return present(alert, animated: true)
        }
        Task {
            await BillingModel.shared.refresh()
            if BillingModel.shared.isPro { startExport(to: destination) } else { present(UIHostingController(rootView: ProStoreView()), animated: true) }
        }
    }

    private func startExport(to destination: LedgerExportController.Destination) {
        guard exportController == nil else { return }
        let controller = LedgerExportController()
        exportController = controller
        controller.start(from: self, ledger: ledger, destination: destination) { [weak self] in self?.exportController = nil }
    }

    func openMap(placeId: EntityID? = nil) {
        navigationController?.pushViewController(LedgerMapViewController(ledgerId: ledger.id, initialPlaceId: placeId), animated: true)
    }

    private var settlementView: AnyView {
        AnyView(NavigationStack {
            List {
                BalanceCardView(settlement: settlement, myParticipantId: myParticipantId, participants: participants) { [weak self] transfer in
                    self?.confirmSettle(transfer)
                }
                .disabled(isReadOnly)
                .listRowBackground(Color.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .navigationTitle("分账")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("完成", systemImage: "checkmark") { [weak self] in self?.dismiss(animated: true) }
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

    func openReceipt(_ id: EntityID, recognize: Bool = false) {
        guard let receipt = receipts.first(where: { $0.receipt.id == id }) ?? (try? AppServices.store.writer.read { try LedgerStore.receipts($0, ledgerId: ledger.id).first { $0.receipt.id == id } }) else { return }
        let hasImage = FileManager.default.fileExists(atPath: AppServices.store.receiptDirectory.appending(path: "\(id.description)/original").path)
        let signInFirst = recognize && hasImage && !isReadOnly && AISource.needsSignIn
        if recognize, hasImage, !isReadOnly, !signInFirst { recognizeReceipt(receipt); return }
        let host = UIHostingController(rootView: ReceiptPreview(receipt: receipt.receipt, onRecognize: hasImage && !isReadOnly ? { [weak self] in
            self?.recognizeReceipt(receipt)
        } : nil))
        host.title = receipt.title
        navigationController?.pushViewController(host, animated: true)
        if signInFirst { askSignIn(for: receipt) }
    }

    private func askSignIn(for receipt: ReceiptStatus) {
        presentSignIn(.receipt, onManual: { [weak self] in self?.writeExpense() }, onSignedIn: { [weak self] in self?.recognizeReceipt(receipt) })
    }

    private func askSignIn(_ text: String?) {
        bottomBar.focusInput(false)
        presentSignIn(.compose(text), onManual: { [weak self] in self?.writeExpense() }, onSignedIn: { [weak self] in
            guard let self, let text else { return }
            bottomBar.onSend?(text)
        })
    }

    private func recognizeReceipt(_ receipt: ReceiptStatus) {
        guard !AISource.needsSignIn else { return askSignIn(for: receipt) }
        do {
            guard let current = try AppServices.store.writer.read({ try LedgerStore.receipts($0, ledgerId: ledger.id).first { $0.receipt.id == receipt.receipt.id } }) else { throw AgentStoreError.invalidMessage }
            let chat = try ChatViewController(ledger: ledger)
            if current.runStatus != "running" { try chat.session.recognizeReceipt(current) }
            navigationController?.pushViewController(chat, animated: true)
        } catch {
            let alert = UIAlertController(title: "小票已保存，暂时无法识别", message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "稍后重试", style: .cancel))
            alert.addLocalAISettings(from: self)
            (navigationController?.topViewController ?? self).present(alert, animated: true)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let inset = max(0, view.bounds.maxY - bottomBar.frame.minY - view.safeAreaInsets.bottom) + 8
        if collectionView.contentInset.bottom != inset {
            collectionView.contentInset.bottom = inset
            collectionView.verticalScrollIndicatorInsets.bottom = inset
        }
        positionFilterBar()
    }

    private func positionFilterBar() {
        let visibleTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        guard let indexPath = dataSource.indexPath(for: .filterSpacer),
              let spacer = collectionView.layoutAttributesForItem(at: indexPath)?.frame else { return }
        filterBar.frame = CGRect(x: 0, y: max(spacer.minY, visibleTop), width: collectionView.bounds.width, height: ExpenseFilterBar.height)
        collectionView.bringSubviewToFront(filterBar)
        let pinned = spacer.minY < visibleTop - 0.5
        collectionView.topEdgeEffect.style = pinned ? .hard : .automatic
        guard pinned != filterBar.interactions.contains(where: { $0 is UIScrollEdgeElementContainerInteraction }) else { return }
        if pinned {
            let edge = UIScrollEdgeElementContainerInteraction()
            edge.scrollView = collectionView
            edge.edge = .top
            filterBar.addInteraction(edge)
        } else {
            filterBar.interactions.filter { $0 is UIScrollEdgeElementContainerInteraction }.forEach(filterBar.removeInteraction)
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
        bottomBar.placeholder = ChatScope.ledger(ledger).placeholder
        bottomBar.modelTitle = ledger.name
        setNeedsUpdateProperties()
        bottomBar.isEnabled = true
        bottomBar.isStreaming = false
        bottomBar.onHeightChange = { [weak self] in self?.view.setNeedsLayout() }
        bottomBar.onModelTap = { [weak self] in self?.openChat() }
        bottomBar.onNoticeTap = { [weak self] in self?.askSignIn(nil) }
        bottomBar.attachmentMenu = UIMenu(children: [
            UIAction(title: "拍照", image: UIImage(systemName: "camera")) { [weak self] _ in self?.scanReceipt(source: .camera) },
            UIAction(title: "照片图库", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.scanReceipt(source: .library) },
            UIAction(title: "聊天记录", image: UIImage(systemName: "bubble.left.and.bubble.right")) { [weak self] _ in self?.openChat() },
        ])
        bottomBar.onSend = { [weak self] text in
            guard let self, let navigationController else { return }
            if AISource.needsSignIn { return askSignIn(text) }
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
                alert.addLocalAISettings(from: self)
                present(alert, animated: true)
            }
        }
    }

    private func configureDataSource() {
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in
            cell.configurationUpdateHandler = nil
            switch item {
            case .receipt(let id):
                guard let receipt = receipts.first(where: { $0.receipt.id == id }) else { return }
                var content = cell.defaultContentConfiguration()
                content.text = "小票 · " + receipt.title
                content.secondaryText = receipt.error ?? "已保存在本机，点击查看或重试"
                content.image = UIImage(systemName: "doc.text.viewfinder")
                cell.contentConfiguration = content
                cell.accessories = [.disclosureIndicator()]
            case .balance:
                cell.contentConfiguration = UIHostingConfiguration { headerCard }.margins(.all, 0)
                cell.backgroundConfiguration = .clear()
                cell.accessories = []
                return
            case .filterSpacer:
                cell.contentConfiguration = UIHostingConfiguration { Color.clear.frame(height: ExpenseFilterBar.height) }.margins(.all, 0)
                cell.backgroundConfiguration = .clear()
                cell.accessories = []
                return
            case .filterResult:
                let summary = ExpenseFilter.summary(Array(rows.values), rates: rates, target: settlement.currency.isEmpty ? total.currency : settlement.currency)
                cell.contentConfiguration = UIHostingConfiguration {
                    FilterResultView(summary: summary) { [weak self] in self?.filterBar.clear() }
                }.margins(.vertical, 0).margins(.horizontal, 0)
                cell.backgroundConfiguration = .clear()
                cell.accessories = []
                return
            case .empty where filter.isActive:
                cell.contentConfiguration = UIHostingConfiguration {
                    ContentUnavailableView {
                        Label("没有符合条件的账目", systemImage: "line.3.horizontal.decrease.circle")
                    } actions: {
                        Button("清除筛选") { [weak self] in self?.filterBar.clear() }
                    }
                }
                cell.backgroundConfiguration = .clear()
                cell.accessories = []
                return
            case .empty:
                cell.contentConfiguration = UIHostingConfiguration {
                    ContentUnavailableView {
                        Label {
                            Text(allRows.isEmpty ? "还没有消费" : "这个月还没有消费")
                        } icon: {
                            Image(.mascot).resizable().scaledToFit().frame(width: 96, height: 96)
                        }
                    } description: {
                        Text("在下面说一笔，或者拍张小票，我来记。")
                    }
                }
                cell.backgroundConfiguration = .clear()
                cell.accessories = []
                return

            case .expense(let id), .transfer(let id):
                guard let row = rows[id] else { return }
                if journey != nil, !filter.isActive {
                    cell.contentConfiguration = UIHostingConfiguration { JourneyExpenseRowView(row: row) }.margins(.vertical, 10).margins(.leading, Spacing.m)
                } else {
                    cell.contentConfiguration = UIHostingConfiguration { ExpenseRowView(row: row) }.margins(.vertical, 10).margins(.leading, Spacing.m)
                }
                cell.configurationUpdateHandler = Self.cardBackground
                cell.accessories = []
            default:
                configureJourneyCell(cell, item)
                cell.configurationUpdateHandler = Self.cardBackground
                cell.accessories = []
            }
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [unowned self] view, _, indexPath in
            if let content = journeyHeader(for: dataSource.sectionIdentifier(for: indexPath.section)) {
                view.contentConfiguration = content.margins(.horizontal, Spacing.xs).margins(.top, Spacing.m).margins(.bottom, Spacing.s)
                return
            }
            guard case .day(let day) = dataSource.sectionIdentifier(for: indexPath.section) else {
                view.contentConfiguration = nil
                return
            }
            let tripDay = Calendar.current.date(from: day).flatMap { TripDay(startsOn: ledger.startsOn, endsOn: ledger.endsOn, on: $0) }?.index
            view.contentConfiguration = UIHostingConfiguration { DayHeaderView(day: day, rows: rows.values.filter { $0.day == day }, tripDay: tripDay) }
                .margins(.horizontal, Spacing.xs).margins(.top, Spacing.m).margins(.bottom, Spacing.s)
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
            try Member.filter(Column("ledgerId") == ledger.id.description && Column("actorId") == store.actorId.description)
                .fetchOne(db)?.participantId
        }
    }

    private func observe() {
        let store = AppServices.store
        observations.append(ValueObservation.tracking { [ledger] db in
            try LedgerStore.receipts(db, ledgerId: ledger.id)
        }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] receipts in
            self?.receipts = receipts
            self?.applyFilter()
        })
        observeStats()
        observations.append(store.observeLedgerRows(ledgerId: ledger.id).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] rows in
            self?.allRows = rows
            self?.applyFilter()
            self?.reloadBalance()
        })
        observeJourney()
        observeChecklistPeople()
        observations.append(ValueObservation.tracking { [ledger] db in
            try Participant.filter(Column("ledgerId") == ledger.id.description && Column("deletedAt") == nil).order(Column("createdAt")).fetchAll(db)
        }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] participants in
            guard let self else { return }
            self.participants = participants
            if ledger.isTrip { applyFilter() }
            reloadBalance()
        })
        observations.append(store.observeSettlement(ledgerId: ledger.id).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] settlement in
            self?.settlement = settlement
            self?.applyFilter()
            self?.reloadBalance()
        })
    }

    func applyFilter(animated: Bool = true) {
        refreshJourney(rows: allRows)
        let shown = filter.isActive ? allRows.filter { filter.matches($0, me: myParticipantId) } : rowsInSelectedMonth(allRows)
        rows = Dictionary(uniqueKeysWithValues: shown.map { ($0.id, $0) })
        filterBar.options = ExpenseFilterBar.Options(
            members: settlement.rows.map { ($0.participantId, $0.participantName) },
            categories: Dictionary(grouping: allRows.filter { $0.kind == .expense }) { $0.category ?? ExpenseFilter.uncategorized }
                .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map(\.key),
            days: Array(Set(allRows.map(\.day))).sorted { ($0.year!, $0.month!, $0.day!) > ($1.year!, $1.month!, $1.day!) },
            hasMe: myParticipantId != nil
        )
        applySnapshot(shown, animated: animated)
    }

    private func applySnapshot(_ rows: [LedgerRow], animated: Bool = true) {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.summary])
        snapshot.appendItems([.balance, .filterSpacer], toSection: .summary)
        snapshot.appendItems(receipts.filter { $0.receipt.isUnprocessed }.map { .receipt($0.receipt.id) }, toSection: .summary)
        if filter.isActive { snapshot.appendItems(rows.isEmpty ? [.filterResult, .empty] : [.filterResult], toSection: .summary) }
        else if let journey { appendJourney(journey, to: &snapshot) }
        else if rows.isEmpty { snapshot.appendItems([.empty], toSection: .summary) }
        let grouped = filter.isActive || journey == nil ? Dictionary(grouping: rows) { $0.day } : [:]
        for day in grouped.keys.sorted(by: { ($0.year!, $0.month!, $0.day!) > ($1.year!, $1.month!, $1.day!) }) {
            snapshot.appendSections([.day(day)])
            snapshot.appendItems(grouped[day]!.map(\.item), toSection: .day(day))
        }
        let previous = dataSource.snapshot()
        snapshot.reloadSections(snapshot.sectionIdentifiers.filter { $0 != .summary && previous.sectionIdentifiers.contains($0) })
        let reconfigurable = ([Item.filterResult, .empty] + receipts.map { .receipt($0.receipt.id) }).filter { previous.indexOfItem($0) != nil && snapshot.indexOfItem($0) != nil }
        if !reconfigurable.isEmpty { snapshot.reconfigureItems(reconfigurable) }
        dataSource.apply(snapshot, animatingDifferences: animated && view.window != nil) { [weak self] in self?.positionFilterBar() }
    }

    private func confirmSettle(_ transfer: PlannedTransfer) {
        guard !isReadOnly else { return }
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

    func reloadBalance() {
        settlementHost?.rootView = settlementView
        updateNavigationTitle()
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(.balance) != nil else { return }
        snapshot.reconfigureItems([.balance, .filterResult].filter { snapshot.indexOfItem($0) != nil })
        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in self?.positionFilterBar() }
    }
}

extension LedgerViewController {
    fileprivate static let cardBackground: (UICollectionViewCell, UICellConfigurationState) -> Void = { cell, state in
        var background = UIBackgroundConfiguration.listCell().updated(for: state)
        if !state.isHighlighted && !state.isSelected { background.backgroundColor = .cardBackground }
        cell.backgroundConfiguration = background
    }
}

extension LedgerViewController: UICollectionViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        positionFilterBar()
        updateNavigationTitle()
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first else { return nil }
        switch dataSource.itemIdentifier(for: indexPath) {
        case .expense(let id), .linked(let id):
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.expenseMenu(id: id) })
        case .plan(let id), .idea(let id):
            return isReadOnly ? nil : UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.planMenu(id: id) })
        case .checklist(let item):
            return checklistMenu(item)
        default: return nil
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        if case .receipt = dataSource.itemIdentifier(for: indexPath) { return true }
        switch dataSource.itemIdentifier(for: indexPath) {
        case .expense, .linked, .plan, .idea, .emptyDay, .blankRun, .checklist: return true
        default: return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if case .receipt(let id) = dataSource.itemIdentifier(for: indexPath) { openReceipt(id); return }
        if selectJourneyItem(dataSource.itemIdentifier(for: indexPath)) { collectionView.deselectItem(at: indexPath, animated: true); return }
        guard case .expense(let id) = dataSource.itemIdentifier(for: indexPath) else { return }
        collectionView.deselectItem(at: indexPath, animated: true)
        present(UINavigationController(rootViewController: ExpenseDetailViewController(expenseId: id, myParticipantId: myParticipantId)), animated: true)
    }
}

private extension LedgerRow {
    var item: LedgerViewController.Item { kind == .transfer ? .transfer(id) : .expense(id) }
}
