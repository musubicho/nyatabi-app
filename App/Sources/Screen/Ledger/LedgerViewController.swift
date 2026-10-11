import CoreLocation
import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

final class LedgerViewController: UIViewController {
    enum Section: Hashable {
        case summary
        case receipts
        case status
        case checklist
        case day(DateComponents)
        case journeyDay(String)
        case journeyBlank(String)
        case pastDays
        case ideas
    }

    enum Item: Hashable {
        case receipt(EntityID)
        case balance
        case groupChat
        case filterSpacer
        case filterResult
        case empty
        case expense(EntityID)
        case transfer(EntityID)
        case plan(EntityID)
        case linked(EntityID)
        case night(EntityID, Int)
        case checkout(EntityID)
        case arrival(EntityID)
        case emptyDay(String)
        case journeyMap(String)
        case blankRun(String)
        case pastDays
        case checklist(TripChecklistItem)
        case idea(EntityID)
    }

    private var exportController: LedgerExportController?
    private var footprintWatch: Task<Void, Never>?
    private var trail: TrailTrip?
    private var receipts: [ReceiptStatus] = []
    private var receiptSource: ReceiptSource?
    private var opensSettlement: Bool
    private(set) var ledger: Ledger
    var plans: [EntityID: Plan] = [:]
    var places: [EntityID: Place] = [:]
    var journey: Journey?
    var didPositionJourney = false
    var journeyTarget: String?
    var journeyScrollAnchor: (Item, CGFloat)?
    var journeyRevealTarget: (String, EntityID?)?
    lazy var journeyMapModel: JourneyMapModel = {
        let model = JourneyMapModel(ledger: ledger)
        model.onDaysChange = { [weak self] in self?.applyFilter(animated: false) }
        return model
    }()
    lazy var layers: JourneyLayers = (UserDefaults.standard.object(forKey: layersKey) as? Int).map(JourneyLayers.init(rawValue:)) ?? .all
    private var layersKey: String { "journey.layers.\(ledger.id)" }
    var expandedBlankRuns: Set<String> = []
    var showsPastDays = false
    let pastOnly: Bool
    var claimedParticipantIds: Set<EntityID> = []
    var othersJoined = false
    var selectedMonth: LedgerMonth
    var selectedDay: Int?
    var didSelectInitialMonth = false
    let monthSwipe = MonthSwipe()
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
    var groupChat: GroupChatEntry?
    var groupChatWatch: Task<Void, Never>?
    var collectionView: UICollectionView!
    var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private(set) var isReadOnly = false
    private let bottomBar = ChatComposerView()
    private lazy var recentChats = RecentChatsView(mode: .ledger(ledger.id))
    private lazy var syncChrome = LedgerSyncChrome(controller: self, ledger: ledger, onReadOnly: { [weak self] readOnly in
        guard let self else { return }
        isReadOnly = readOnly
        let membershipReadOnly = (try? AppServices.store.writer.read { try LedgerStore.isLedgerMembershipReadOnly($0, ledgerId: ledger.id) }) ?? true
        bottomBar.isHidden = membershipReadOnly
        bottomBar.showsAttachments = !readOnly
        recentChats.isAvailable = !membershipReadOnly
        if let fresh = try? AppServices.store.writer.read({ try Ledger.fetchOne($0, key: ledger.id) }) { ledgerDidChange(to: fresh) }
        applyFilter(animated: false)
        setNeedsUpdateProperties()
        configureNavigationMenu()
        settlementHost?.rootView = settlementView
    }) { [weak self] name in
        if let self { Toast.show(String(localized: "You joined “\(ledger.name)” as “\(name)”")) }
        self?.loadMyParticipant()
        self?.reloadBalance()
        self?.applyFilter(animated: false)
    }

    init(ledger: Ledger, receiptSource: ReceiptSource? = nil, opensSettlement: Bool = false, pastOnly: Bool = false) {
        self.pastOnly = pastOnly
        self.receiptSource = receiptSource
        self.opensSettlement = opensSettlement
        self.ledger = ledger
        isReadOnly = ledger.archivedAt != nil
        selectedMonth = LedgerMonth.initial([], archivedAt: ledger.archivedAt, now: Date(), in: HomePicker.zone(of: ledger))
        super.init(nibName: nil, bundle: nil)
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.backButtonTitle = ledger.name
        configureNavigationMenu()
    }

    private func configureNavigationMenu() {
        let ledger = self.ledger
        navigationItem.titleMenuProvider = canSwitchTripView ? { [weak self] _ in self?.tripViewMenu() } : nil
        let invite = UIAction(title: String(localized: "Invite"), musubi: "person.badge.plus", attributes: isReadOnly ? .disabled : []) { [weak self] _ in
            self?.navigationController?.pushViewController(InviteViewController(ledger: ledger), animated: true)
        }
        let exportTrack = trail.map { _ in
            UIAction(title: String(localized: "Export Track"), subtitle: String(localized: "GPX, CSV, GeoJSON or KML"),
                     musubi: "point.bottomleft.forward.to.point.topright.scurvepath") { [weak self] _ in self?.openTrail(.export) }
        }
        navigationItem.rightBarButtonItems = [UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIAction(title: String(localized: "Export Excel Spreadsheet"), musubi: "square.and.arrow.up") { [weak self] _ in self?.exportLedger(to: .share) },
        ] + [exportTrack].compactMap { $0 } + [
            UIAction(title: String(localized: "Save As…"), musubi: "folder") { [weak self] _ in self?.exportLedger(to: .files) },
            UIAction(title: String(localized: "Stats"), musubi: "chart.pie") { [weak self] _ in self?.openStats() },
        ] + (DeveloperMode.isSandbox ? [] : [invite]) + [
            UIAction(title: ledger.isTrip ? String(localized: "Trip Settings") : String(localized: "Ledger Settings"), musubi: "gearshape", attributes: isReadOnly ? .disabled : []) { [weak self] _ in
                self?.navigationController?.pushViewController(LedgerSettingsViewController(ledgerId: ledger.id), animated: true)
            },
        ]))]
        navigationItem.rightBarButtonItems?.first?.accessibilityLabel = String(localized: "More")
    }

    override func updateProperties() {
        super.updateProperties()
        guard bottomBar.superview === view else { return }
        let needsSignIn = AISource.needsSignIn
        bottomBar.placeholder = ChatScope.ledger(ledger).placeholder
        bottomBar.showsAttachments = !isReadOnly
        bottomBar.notice = needsSignIn ? AISource.signInNotice : ledger.archivedAt != nil ? String(localized: "Completed · Read-only analysis") : nil
        bottomBar.noticeAction = needsSignIn ? String(localized: "Sign In") : nil
    }

    func ledgerDidChange(to fresh: Ledger) {
        guard fresh != ledger else { return }
        ledger = fresh
        loadTrail()
        navigationItem.backButtonTitle = ledger.name
        if bottomBar.superview === view {
            bottomBar.placeholder = ChatScope.ledger(ledger).placeholder
        }
        setNeedsUpdateProperties()
        observeStats()
    }

    private func writeExpense() {
        guard !isReadOnly else { return }
        ExpenseForm.present(from: self, ledger: ledger)
    }

    private var headerCard: LedgerHeaderCard { makeHeaderCard(withSections: true) }

    private func makeHeaderCard(withSections: Bool) -> LedgerHeaderCard {
        LedgerHeaderCard(
            ledger: ledger, plans: Array(plans.values), participants: participants, total: total, missingRates: missingRates,
            expenseCount: allRows.count(where: { $0.kind == .expense }), settlement: settlement, myParticipantId: myParticipantId,
            isReadOnly: isReadOnly, daily: withSections ? dailyHero : nil, trip: withSections ? tripHero : nil,
            onSettlement: { [weak self] in self?.showSettlement() },
            onStats: { [weak self] in self?.openStats() },
            onMap: { [weak self] in self?.openMap() },
            onCompanions: { [weak self] in self?.openJourneyMap(companions: true) },
            trail: withSections ? trail : nil,
            onTrail: { [weak self] in self?.openTrail($0) },
            onWrite: { [weak self] in self?.writeExpense() },
            onMonth: { [weak self] in self?.moveMonth(by: $0) },
            onPickMonth: { [weak self] in self?.pickMonth() },
            onDay: { [weak self] in self?.selectDay($0) },
            onPlan: { [weak self] in self?.openHeroPlan($0) },
            monthSwipe: monthSwipe,
            view: tripView
        )
    }

    private func updateNavigationTitle() {
        if pastOnly { return navigationItem.title = pastDaysSummary?.title }
        guard isViewLoaded, let indexPath = dataSource.indexPath(for: .balance) else { return }
        let visibleTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        let cardBottom = collectionView.layoutAttributesForItem(at: indexPath)?.frame.maxY ?? 0
        let card = makeHeaderCard(withSections: false)
        if let view = tripView {
            navigationItem.attributedTitle = AttributedString(ledger.name)
            navigationItem.attributedSubtitle = AttributedString([canSwitchTripView ? view.title : nil, card.caption].compactMap { $0 }.joined(separator: " · "))
            return
        }
        // Keep the title in the bar so its scroll-edge backdrop doesn't appear/disappear at a threshold.
        let opacity = min(1, max(0, (visibleTop - (cardBottom - 40)) / 40))
        var title = AttributedString(ledger.name)
        title.uiKit.foregroundColor = UIColor.label.withAlphaComponent(card.showsName ? opacity : 1)
        navigationItem.attributedTitle = title
        let subtitleText = card.showsName ? card.navigationSubtitle : opacity < 0.5 ? card.infoLine : card.navigationSubtitle ?? card.infoLine
        navigationItem.attributedSubtitle = subtitleText.map {
            var subtitle = AttributedString($0)
            subtitle.uiKit.foregroundColor = UIColor.secondaryLabel.withAlphaComponent(card.showsName ? opacity : 1)
            return subtitle
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        if ledger.isTrip { watchFootprintStrip() }
        loadTrail()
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
        if !isReadOnly, presentedViewController == nil { FootprintIntro.presentIfNeeded(for: ledger, from: self) }
    }

    isolated deinit {
        footprintWatch?.cancel()
        groupChatWatch?.cancel()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if bottomBar.superview !== view { configureBottomBar() }
        recentChats.observe()
        for indexPath in collectionView.indexPathsForSelectedItems ?? [] {
            collectionView.deselectItem(at: indexPath, animated: animated)
        }
    }

    private func configureCollectionView() {
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.headerMode = .supplementary
        config.headerTopPadding = 0
        config.backgroundColor = .pageBackground
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self, !isReadOnly else { return nil }
            switch dataSource.itemIdentifier(for: indexPath) {
            case .expense(let id), .linked(let id): return expenseSwipeActions(id: id)
            case .plan(let id), .idea(let id): return planSwipeActions(id: id)
            case .transfer(let id):
                return UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: String(localized: "Delete")) { _, _, done in
                    do { try AppServices.store.deleteTransfer(id: id); done(true) } catch { done(false) }
                }])
            default: return nil
            }
        }
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            var sectionConfig = config
            let kind = self?.dataSource?.sectionIdentifier(for: index)
            let blank = if case .journeyBlank = kind { true } else { kind == .pastDays }
            if blank || [.summary, .receipts, .status].contains(kind) { sectionConfig.headerMode = .none }
            let section = NSCollectionLayoutSection.list(using: sectionConfig, layoutEnvironment: environment)
            section.contentInsets.top = kind == .summary ? Spacing.s : blank ? Spacing.m : 0
            section.contentInsets.bottom = kind == .summary || kind == .status ? 0 : Spacing.xs
            return kind == .summary || kind == .status ? .unclippedList(placedLike: section, environment: environment) : section
        }
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .pageBackground
        collectionView.topEdgeEffect.style = .soft
        collectionView.delegate = self
        collectionView.keyboardDismissMode = .interactive
        view.addSubview(collectionView)
        addMonthSwipe()

        filterBar.onChange = { [weak self] filter in
            self?.filter = filter
            self?.applyFilter(animated: false)
        }
        filterBar.onLayersChange = { [weak self] layers in
            guard let self else { return }
            self.layers = layers
            UserDefaults.standard.set(layers.rawValue, forKey: layersKey)
            captureJourneyAnchor()
            applyFilter(animated: false)
        }
        if !pastOnly { collectionView.addSubview(filterBar) }

        configureBottomBar()
        collectionView.contentInset.bottom = 72
        collectionView.verticalScrollIndicatorInsets.bottom = 72
    }

    private func exportLedger(to destination: LedgerExportController.Destination) {
        guard AISource.current != .local else { return startExport(to: destination) }
        guard AccountModel.shared.isSignedIn else {
            let alert = UIAlertController(title: String(localized: "Export is a Nyatabi Pro feature"), message: String(localized: "Sign in to Nyatabi and subscribe to Pro to export Excel spreadsheets."), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
            alert.addAction(UIAlertAction(title: String(localized: "Sign In"), style: .default) { [weak self] _ in
                self?.navigationController?.pushViewController(AgentSettingsViewController(), animated: true)
            })
            return present(alert, animated: true)
        }
        Task {
            await BillingModel.shared.refresh()
            if BillingModel.shared.isPro { startExport(to: destination) } else { present(UIHostingController(rootView: PaywallSheet(context: .export) { [weak self] in self?.startExport(to: destination) }), animated: true) }
        }
    }

    private func startExport(to destination: LedgerExportController.Destination) {
        guard exportController == nil else { return }
        let controller = LedgerExportController()
        exportController = controller
        controller.start(from: self, ledger: ledger, destination: destination) { [weak self] in self?.exportController = nil }
    }

    func openMap(placeId: EntityID? = nil, expenseId: EntityID? = nil) {
        if ledger.isTrip { openJourneyMap(placeId: placeId, expenseId: expenseId); return }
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
            .contentMargins(.top, Spacing.s, for: .scrollContent)
            .scrollEdgeEffectStyle(.hard, for: .bottom)
            .safeAreaBar(edge: .bottom, spacing: Spacing.l) {
                if !isReadOnly {
                    SettleActionButton(settlement: settlement, myParticipantId: myParticipantId) { [weak self] transfer in
                        self?.confirmSettle(transfer)
                    }
                }
            }
            .navigationTitle("Balances")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button("Done", systemImage: "checkmark") { [weak self] in self?.dismiss(animated: true) }
            } }
        })
    }

    private func showSettlement() {
        let host = UIHostingController(rootView: settlementView)
        host.sheetPresentationController?.detents = [.medium(), .large()]
        settlementHost = host
        present(host, animated: true)
    }

    private func updateRecentChatsDraft() {
        recentChats.composerEmpty = bottomBar.text.isEmpty && bottomBar.attachments.isEmpty
    }

    @discardableResult
    func openChat() -> ChatViewController? {
        guard let chat = try? ChatViewController(ledger: ledger) else { return nil }
        bottomBar.focusInput(false)
        navigationController?.pushViewController(chat, animated: true)
        return chat
    }

    func openReceipt(_ id: EntityID, recognize: Bool = false) {
        navigationController?.pushViewController(ReceiptResultViewController(ledger: ledger, receiptId: id, recognize: recognize, readOnly: isReadOnly), animated: true)
    }

    private func askSignIn(_ text: String) {
        bottomBar.focusInput(false)
        presentSignIn(.compose(text), onManual: { [weak self] in self?.writeExpense() }, onSignedIn: { [weak self] in
            self?.bottomBar.onSend?(text)
        })
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let top = recentChats.isHidden ? bottomBar.frame.minY : min(bottomBar.frame.minY, recentChats.frame.minY)
        let inset = max(0, view.bounds.maxY - top - view.safeAreaInsets.bottom) + 8
        if collectionView.contentInset.bottom != inset {
            collectionView.contentInset.bottom = inset
            collectionView.verticalScrollIndicatorInsets.bottom = inset
        }
        positionFilterBar()
        updateNavigationTitle()
    }

    private func positionFilterBar() {
        let visibleTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        guard let indexPath = dataSource.indexPath(for: .filterSpacer),
              let spacer = collectionView.layoutAttributesForItem(at: indexPath)?.frame else { return }
        filterBar.frame = CGRect(x: 0, y: max(spacer.minY, visibleTop), width: collectionView.bounds.width, height: ExpenseFilterBar.height)
        collectionView.bringSubviewToFront(filterBar)
        let pinned = spacer.minY < visibleTop - 0.5
        guard pinned != filterBar.interactions.contains(where: { $0 is UIScrollEdgeElementContainerInteraction }) else { return }
        if pinned {
            let edge = UIScrollEdgeElementContainerInteraction()
            edge.scrollView = collectionView
            edge.edge = .top
            collectionView.topEdgeEffect.style = .hard
            filterBar.addInteraction(edge)
        } else {
            collectionView.topEdgeEffect.style = .automatic
            filterBar.interactions.filter { $0 is UIScrollEdgeElementContainerInteraction }.forEach(filterBar.removeInteraction)
        }
    }

    private func configureBottomBar() {
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        if recentChats.superview !== view {
            recentChats.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(recentChats)
            let fallback = recentChats.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
            fallback.priority = .defaultLow
            NSLayoutConstraint.activate([
                recentChats.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                recentChats.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                fallback,
            ])
            recentChats.onOpen = { [weak self] _ in
                self?.openChat()
            }
        }
        if bottomBar.superview !== view {
            view.addSubview(bottomBar)
            NSLayoutConstraint.activate([
                bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                bottomBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
                recentChats.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            ])
        }
        recentChats.composerFocused = false
        recentChats.composerEmpty = bottomBar.text.isEmpty && bottomBar.attachments.isEmpty
        bottomBar.onFocusChange = { [weak self] in self?.recentChats.composerFocused = $0 }
        bottomBar.onTextChange = { [weak self] _ in self?.updateRecentChatsDraft() }
        bottomBar.onAttachmentsChange = { [weak self] in self?.updateRecentChatsDraft() }
        bottomBar.attachScrollEdge(to: collectionView)
        bottomBar.placeholder = ChatScope.ledger(ledger).placeholder
        setNeedsUpdateProperties()
        bottomBar.isEnabled = true
        bottomBar.isStreaming = false
        bottomBar.onHeightChange = { [weak self] in self?.view.setNeedsLayout() }
        bottomBar.onNoticeTap = { [weak self] in
            self?.bottomBar.focusInput(false)
            self?.present(LoginViewController(), animated: true)
        }
        bottomBar.attachmentLabel = String(localized: "Add Receipt")
        bottomBar.attachmentActions = { [weak self] in
            guard let self else { return [] }
            return [
                UIAction(title: String(localized: "Receipt"), musubi: "doc.viewfinder") { [weak self] _ in self?.scanReceipt(source: .camera) },
            ] + bottomBar.photoActions() + [
                UIAction(title: String(localized: "Chat History"), musubi: "bubble.left.and.bubble.right") { [weak self] _ in self?.openChat() },
            ]
        }
        bottomBar.onSend = { [weak self] text in
            guard let self, let navigationController else { return }
            if AISource.needsSignIn { return askSignIn(text) }
            withAIConsent { [self] in
                let origin = bottomBar.sendOrigin()
                do {
                    let chat = try ChatViewController(ledger: ledger, composer: bottomBar)
                    if let window = view.window {
                        let frame = bottomBar.convert(bottomBar.bounds, to: window)
                        window.addSubview(bottomBar)
                        bottomBar.translatesAutoresizingMaskIntoConstraints = true
                        bottomBar.frame = frame
                    }
                    let images = bottomBar.agentImages
                    try chat.startMessage(text, images: images, origin: images.isEmpty ? origin : nil)
                    bottomBar.clear()
                    // The composer stays in place; the text flight is the page transition.
                    navigationController.pushViewController(chat, animated: false)
                } catch {
                    configureBottomBar()
                    let alert = UIAlertController(title: String(localized: "Couldn't send"), message: NetworkFailure.message(error), preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
                    alert.addLocalAISettings(from: self)
                    present(alert, animated: true)
                }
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
                content.text = String(localized: "Receipt · \(ExpenseDates.label(receipt.receipt.createdAt, nil))")
                content.secondaryText = receipt.title
                content.image = MusubiIcon.uiImage(for: "doc.text.viewfinder")
                cell.contentConfiguration = content
                cell.accessories = [.disclosureIndicator()]
            case .groupChat:
                configureGroupChat(cell)
                return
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
                        Label("No matching expenses", musubi: "line.3.horizontal.decrease.circle", size: 56)
                    } actions: {
                        Button("Clear Filters") { [weak self] in self?.filterBar.clear() }
                    }
                }
                cell.backgroundConfiguration = .clear()
                cell.accessories = []
                return
            case .empty:
                cell.contentConfiguration = UIHostingConfiguration {
                    VStack(spacing: Spacing.s) {
                        Image(.mascot).resizable().scaledToFit().frame(width: 112, height: 112).accessibilityHidden(true)
                        Text(allRows.isEmpty ? "No expenses yet" : "No expenses this month").font(.system(.title3, design: .rounded, weight: .bold))
                        Text("Say an expense below or snap a receipt, and I'll record it.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Spacing.xl)
                    .accessibilityElement(children: .combine)
                }
                cell.backgroundConfiguration = .clear()
                cell.accessories = []
                return

            case .expense(let id), .transfer(let id):
                guard let row = rows[id] else { return }
                if journey != nil, !filter.isActive, tripView != .ledger {
                    cell.contentConfiguration = UIHostingConfiguration { ExpenseRowView(row: row, leadsWithTime: true) }.margins(.vertical, 10).margins(.leading, Spacing.m)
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
        observeGroupChat()
        observations.append(store.observeLedgerRows(ledgerId: ledger.id).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] rows in
            guard let self else { return }
            allRows = rows
            if !didSelectInitialMonth {
                didSelectInitialMonth = true
                selectedMonth = LedgerMonth.initial(rows, archivedAt: ledger.archivedAt, now: Date(), in: HomePicker.zone(of: ledger))
                observeStats()
            }
            applyFilter()
            reloadBalance()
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
        let shown = filter.isActive ? allRows.filter { filter.matches($0, me: myParticipantId) } : tripView == .ledger ? allRows : rowsInSelectedMonth(allRows)
        rows = Dictionary(uniqueKeysWithValues: shown.map { ($0.id, $0) })
        filterBar.options = ExpenseFilterBar.Options(
            members: settlement.rows.map { ($0.participantId, $0.participantName) },
            categories: Dictionary(grouping: allRows.filter { $0.kind == .expense }) { $0.category ?? ExpenseFilter.uncategorized }
                .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map(\.key),
            days: Array(Set(allRows.map(\.day))).sorted { ($0.year!, $0.month!, $0.day!) > ($1.year!, $1.month!, $1.day!) },
            hasMe: myParticipantId != nil
        )
        filterBar.layers = ledger.isTrip && tripView != .ledger ? layers : nil
        applySnapshot(shown, animated: animated)
    }

    private func applySnapshot(_ rows: [LedgerRow], animated: Bool = true) {
        if journey != nil, journeyScrollAnchor == nil, journeyRevealTarget == nil { captureJourneyAnchor() }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if !pastOnly {
            snapshot.appendSections([.summary])
            snapshot.appendItems([.balance] + (groupChat == nil ? [] : [.groupChat]) + [.filterSpacer], toSection: .summary)
        }
        let unprocessed = pastOnly ? [] : receipts.filter { $0.receipt.isUnprocessed }.map { Item.receipt($0.receipt.id) }
        if !unprocessed.isEmpty {
            snapshot.appendSections([.receipts])
            snapshot.appendItems(unprocessed, toSection: .receipts)
        }
        let journey = tripView == .ledger ? nil : journey
        let status: [Item] = filter.isActive ? (rows.isEmpty ? [.filterResult, .empty] : [.filterResult]) : journey == nil && rows.isEmpty ? [.empty] : []
        if !status.isEmpty {
            snapshot.appendSections([.status])
            snapshot.appendItems(status, toSection: .status)
        }
        if !filter.isActive, let journey { appendJourney(journey, to: &snapshot) }
        let grouped = filter.isActive || journey == nil ? Dictionary(grouping: rows) { $0.day } : [:]
        for day in grouped.keys.sorted(by: { ($0.year!, $0.month!, $0.day!) > ($1.year!, $1.month!, $1.day!) }) {
            snapshot.appendSections([.day(day)])
            snapshot.appendItems(grouped[day]!.map(\.item), toSection: .day(day))
        }
        let previous = dataSource.snapshot()
        snapshot.reloadSections(snapshot.sectionIdentifiers.filter { ![.summary, .receipts, .status].contains($0) && previous.sectionIdentifiers.contains($0) })
        let reconfigurable = ([Item.filterResult, .empty] + receipts.map { .receipt($0.receipt.id) }).filter { previous.indexOfItem($0) != nil && snapshot.indexOfItem($0) != nil }
        if !reconfigurable.isEmpty { snapshot.reconfigureItems(reconfigurable) }
        dataSource.apply(snapshot, animatingDifferences: animated && view.window != nil) { [weak self] in
            self?.restoreJourneyAnchor()
            self?.positionFilterBar()
        }
    }

    private func confirmSettle(_ transfer: PlannedTransfer) {
        guard !isReadOnly else { return }
        let amount = Money(minor: transfer.minor, currency: settlement.currency)
        let alert = UIAlertController(
            title: String(localized: "Record Repayment"),
            message: String(localized: "Did \(settlement.name(transfer.from)) pay \(settlement.name(transfer.to)) \(amount.formatted)?"),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Record"), style: .default) { [weak self] _ in
            guard let self else { return }
            do {
                try AppServices.store.recordTransfer(ledgerId: ledger.id, from: transfer.from, to: transfer.to, amount: amount)
            } catch {
                let failure = UIAlertController(title: String(localized: "Couldn't record"), message: NetworkFailure.message(error), preferredStyle: .alert)
                failure.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                (presentedViewController ?? self).present(failure, animated: true)
            }
        })
        (presentedViewController ?? self).present(alert, animated: true)
    }

    // The strip lives in a self-sizing hosted header, which keeps its old height unless the item is reconfigured.
    private func watchFootprintStrip() {
        let ledgerId = ledger.id
        footprintWatch = Task { [weak self] in
            var last: (Bool, CLAuthorizationStatus, Bool, Int, Bool)?
            for await state in Observations({ (BillingModel.shared.isPro, FootprintRecorder.shared.authorization, FootprintRecorder.shared.isRecordingManually(ledgerId: ledgerId),
                                               CompanionLocations.shared.companions(in: ledgerId).count { $0.fix != nil }, CompanionLocations.shared.isSharing(ledgerId)) }) {
                guard let self else { return }
                if let last, last == state { continue }
                if last != nil { reloadBalance() }
                last = state
            }
        }
    }

    private func loadTrail() {
        trail = ledger.isTrip && TripStage(ledger: ledger, now: .now) == .finished ? TrailTripLoader.load(ledger) : nil
        configureNavigationMenu()
    }

    private func openTrail(_ action: TrailAction, days: Set<String>? = nil, from presenter: UIViewController? = nil) {
        guard let trail else { return }
        switch action {
        case .replay:
            let ledger = ledger
            weak var host: UIViewController?
            let replay = UIHostingController(rootView: TrailProLive {
                TrailReplayView(trip: trail, summary: { RecapVideo.summary(ledger) }) { [weak self] in self?.openTrail(.export, from: host) }
            })
            host = replay
            replay.modalPresentationStyle = .fullScreen
            present(replay, animated: true)
        case .days:
            let recap = UIHostingController(rootView: TrailProLive {
                TrailDayRecapView(trip: trail) { [weak self] date in self?.openTrail(.export, days: date.map { [$0] }) }
            })
            recap.title = String(localized: "By Day")
            recap.navigationItem.largeTitleDisplayMode = .never
            navigationController?.pushViewController(recap, animated: true)
        case .export:
            let host = presenter ?? navigationController?.topViewController ?? self
            let exportSheet = { host.present(UIHostingController(rootView: TrailExportSheet(trip: trail, days: days)), animated: true) }
            guard BillingModel.shared.isPro else {
                return host.present(UIHostingController(rootView: PaywallSheet(context: .trackExport) { exportSheet() }), animated: true)
            }
            exportSheet()
        }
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
            return UIContextMenuConfiguration(identifier: id.description as NSString, previewProvider: { [weak self] in self?.expensePreview(id: id) },
                                              actionProvider: { [weak self] _ in self?.expenseMenu(id: id) })
        case .plan(let id), .idea(let id):
            return isReadOnly ? nil : UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.planMenu(id: id) })
        case .checklist(let item):
            return checklistMenu(item)
        case .receipt(let id):
            return isReadOnly ? nil : UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.receiptMenu(id: id) })
        default: return nil
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        if case .receipt = dataSource.itemIdentifier(for: indexPath) { return true }
        switch dataSource.itemIdentifier(for: indexPath) {
        case .expense, .linked, .plan, .idea, .emptyDay, .blankRun, .pastDays, .checklist: return true
        default: return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if case .receipt(let id) = dataSource.itemIdentifier(for: indexPath) { openReceipt(id); return }
        if selectJourneyItem(dataSource.itemIdentifier(for: indexPath)) { collectionView.deselectItem(at: indexPath, animated: true); return }
        guard case .expense(let id) = dataSource.itemIdentifier(for: indexPath) else { return }
        collectionView.deselectItem(at: indexPath, animated: true)
        openExpense(id: id)
    }
}

private extension LedgerRow {
    var item: LedgerViewController.Item { kind == .transfer ? .transfer(id) : .expense(id) }
}
