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
        case alternatives(EntityID)
        case alternative(EntityID)
    }

    var exportController: LedgerExportController?
    var footprintWatch: Task<Void, Never>?
    var trail: TrailTrip?
    var receipts: [ReceiptStatus] = []
    private var receiptSource: ReceiptSource?
    private var opensSettlement: Bool
    private(set) var ledger: Ledger
    var plans: [EntityID: Plan] = [:]
    var alternatives: [EntityID: [PlanAlternative]] = [:]
    var expandedAlternatives: Set<EntityID> = []
    var places: [EntityID: Place] = [:]
    var journey: Journey?
    var didPositionJourney = false
    var journeyTarget: String?
    var besideChat = false {
        didSet { setNeedsUpdateProperties() }
    }
    var journeyScrollAnchor: (Item, CGFloat)?
    var journeyRevealTarget: (String, EntityID?)?
    lazy var journeyMapModel: JourneyMapModel = {
        let model = JourneyMapModel(ledger: ledger)
        model.onDaysChange = { [weak self] in self?.applyFilter(animated: false) }
        return model
    }()
    lazy var layers: JourneyLayers = (UserDefaults.standard.object(forKey: layersKey) as? Int).map(JourneyLayers.init(rawValue:)) ?? .all
    var layersKey: String { "journey.layers.\(ledger.id)" }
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
    var statPeople: [LedgerStats.Person] = []
    var myShare: Money? { statPeople.first { $0.participantId == myParticipantId }?.total }
    var missingRates: [String] = []
    var settlementHost: UIHostingController<AnyView>?
    var rows: [EntityID: LedgerRow] = [:]
    var allRows: [LedgerRow] = []
    var filter = ExpenseFilter()
    var rates: [String: Decimal] = [:]
    let filterBar = ExpenseFilterBar()
    var settlement = Settlement(currency: "", rows: [], missingRates: [])
    var myParticipantId: EntityID?
    var participants: [Participant] = []
    var observations: [AnyDatabaseCancellable] = []
    var groupChat: GroupChatEntry?
    var groupChatWatch: Task<Void, Never>?
    var collectionView: UICollectionView!
    var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private(set) var isReadOnly = false
    private var isMembershipReadOnly = false
    private var showsAI = AISource.isEnabled
    let bottomBar = ChatComposerView()
    let signInBar = AISignInBar()
    lazy var recentChats = RecentChatsView(mode: .ledger(ledger.id))
    private lazy var syncChrome = LedgerSyncChrome(controller: self, ledger: ledger, onReadOnly: { [weak self] readOnly in
        guard let self else { return }
        isReadOnly = readOnly
        isMembershipReadOnly = (try? AppServices.store.writer.read { try LedgerStore.isLedgerMembershipReadOnly($0, ledgerId: ledger.id) }) ?? true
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

    func configureNavigationMenu() {
        let ledger = self.ledger
        navigationItem.titleMenuProvider = canSwitchTripView ? { [weak self] _ in self?.tripViewMenu() } : nil
        let invite = UIAction(title: String(localized: "Invite"), musubi: "person.badge.plus", attributes: isReadOnly ? .disabled : []) { [weak self] _ in
            self?.navigationController?.pushViewController(InviteViewController(ledger: ledger), animated: true)
        }
        let shareJourney: UIAction? = ledger.isTrip && !DeveloperMode.isSandbox ? UIAction(
            title: String(localized: "Share Itinerary"), musubi: "square.and.arrow.up",
            attributes: (try? AppServices.store.isOwner(ledgerId: ledger.id)) == true ? [] : .disabled
        ) { [weak self] _ in
            self?.present(UINavigationController(rootViewController: JourneyShareManageController(ledger: ledger, date: nil)), animated: true)
        } : nil
        let shareCard = trail.map { _ in
            UIAction(title: String(localized: "Share Footprint Card"), musubi: "square.and.arrow.up") { [weak self] _ in self?.openTrail(.share) }
        }
        let exportTrack = trail.map { _ in
            UIAction(title: String(localized: "Export Track"), subtitle: String(localized: "GPX, CSV, GeoJSON or KML"),
                     musubi: "point.bottomleft.forward.to.point.topright.scurvepath") { [weak self] _ in self?.openTrail(.export) }
        }
        navigationItem.rightBarButtonItems = [UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIAction(title: String(localized: "Export Excel Spreadsheet"), musubi: "square.and.arrow.up") { [weak self] _ in self?.exportLedger(to: .share) },
        ] + [shareJourney, shareCard, exportTrack].compactMap { $0 } + [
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
        let needsSignIn = AISource.needsSignIn
        let composes = AISource.isEnabled && !needsSignIn && !isMembershipReadOnly && !besideChat
        signInBar.isHidden = !needsSignIn || isMembershipReadOnly || besideChat
        recentChats.isAvailable = composes
        view.setNeedsLayout()
        if showsAI != AISource.isEnabled {
            showsAI = AISource.isEnabled
            applyFilter(animated: false)
        }
        guard bottomBar.superview === view else { return }
        bottomBar.isHidden = !composes
        bottomBar.placeholder = ChatScope.ledger(ledger).placeholder
        bottomBar.showsAttachments = !isReadOnly
        bottomBar.notice = ledger.archivedAt != nil ? String(localized: "Completed · Read-only analysis") : nil
        bottomBar.noticeAction = nil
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

    func writeExpense() {
        guard !isReadOnly else { return }
        ExpenseForm.present(from: self, ledger: ledger)
    }

    var headerCard: LedgerHeaderCard { makeHeaderCard(withSections: true) }

    private func makeHeaderCard(withSections: Bool) -> LedgerHeaderCard {
        LedgerHeaderCard(
            ledger: ledger, plans: Array(plans.values), participants: participants, total: total, myShare: myShare, missingRates: missingRates,
            expenseCount: allRows.count(where: { $0.kind == .expense }), settlement: settlement, myParticipantId: myParticipantId,
            isReadOnly: isReadOnly, daily: withSections ? dailyHero : nil, trip: withSections ? tripHero : nil,
            onSettlement: { [weak self] in self?.showSettlement() },
            onStats: { [weak self] in self?.openStats() },
            onYearStats: { [weak self] in self?.openYearStats() },
            onAllStats: { [weak self] in self?.openAllStats() },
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

    func updateNavigationTitle() {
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
        AIPrivacy.shared.warmUp()
        syncChrome.claimIfNeeded()
        if ledger.isTrip { WeatherNotices.pull() }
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

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bars: [UIView] = [bottomBar, signInBar, recentChats]
        let top = bars.filter { $0.superview === view && !$0.isHidden }.map(\.frame.minY).min() ?? view.bounds.maxY - view.safeAreaInsets.bottom
        let inset = max(0, view.bounds.maxY - top - view.safeAreaInsets.bottom) + 8
        if collectionView.contentInset.bottom != inset {
            collectionView.contentInset.bottom = inset
            collectionView.verticalScrollIndicatorInsets.bottom = inset
        }
        positionFilterBar()
        updateNavigationTitle()
    }
}

extension LedgerViewController {
    static let cardBackground: (UICollectionViewCell, UICellConfigurationState) -> Void = { cell, state in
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
        case .alternative(let id):
            return isReadOnly ? nil : UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.alternativeMenu(id: id) })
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
        case .expense, .linked, .plan, .idea, .emptyDay, .blankRun, .pastDays, .checklist, .alternatives, .alternative: return true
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
