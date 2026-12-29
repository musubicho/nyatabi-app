import AgentClient
import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

final class ChatViewController: UIViewController {
    enum Section { case main }
    struct Item: Hashable {
        var id: EntityID
        var bubble = 0
    }
    static let referenceItem = Item(id: EntityID(rawValue: 0))
    static let statusItem = Item(id: EntityID(rawValue: 1))
    enum PlaceLookup { case searching, candidates([Candidate]) }

    let session: ChatSession
    var messages: [EntityID: Message] = [:]
    var editingMessage: Message?
    var draftBeforeEdit = ""
    var attachmentsBeforeEdit: [ComposerAttachment] = []
    var selectionBeforeEdit = NSRange(location: 0, length: 0)
    var observation: AnyDatabaseCancellable?
    var ledgerObservation: AnyDatabaseCancellable?
    var collectionView: ChatCollectionView!
    let jumpButton = UIButton(configuration: .glass())
    var jumpBottom: NSLayoutConstraint!
    var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    let composer: ChatComposerView
    var startingSend = false
    var pendingSend: (id: EntityID, origin: ChatSendOrigin, arcs: Bool)?
    var cancelSendAnimation: (() -> Void)?
    private var focusOnArrival: Bool
    private var revisingCard: EntityID?
    var pinnedToBottom = true {
        didSet { if pinnedToBottom { unseenCount = 0 } }
    }
    var unseenCount = 0 {
        didSet { if unseenCount != oldValue { updateJumpButtonContent() } }
    }
    // Keep the occupied viewport when a status row disappears or a card contracts. Released by the next user turn.
    var minimumBottomOffset: CGFloat?
    var placeLookups: [EntityID: PlaceLookup] = [:]
    var planRoutes: [EntityID: PlanRouteModel] = [:]
    var placeOverrides: [EntityID: ProposalPlaceChoice] = [:]
    // The place the agent attached to an expense card by ref, once known; it leads that card's candidates.
    var attachedPlaces: [EntityID: Candidate] = [:]
    var planOverrides: [EntityID: ProposalPlanChoice] = [:]
    var cardErrors: [EntityID: String] = [:]
    var memoryCards: [EntityID: MemoryCardState] = [:]
    // Rates fetched for import cards' totals, per card, and the cards whose fetch has started.
    var importRates: [EntityID: [String: Decimal]] = [:]
    var importRateFetches: Set<EntityID> = []
    var acceptingProposal: EntityID?
    // An action card's export, kept while its progress and share sheet are up.
    var exportController: LedgerExportController?
    var images: [EntityID: [BubblePhoto]] = [:]
    let photoUploads = ChatPhotoUploads()
    var shownStatus: AgentStatus?
    // The cards after the first that the reply is writing, each in a row of its own under the status row, as the list shows them.
    var shownQueued: [Message] = []
    var statusExpanded = false
    var morphingStatus = false
    var waitingCards: Set<EntityID> = []
    var hiddenCards: Set<EntityID> = []
    var choiceSelections: [EntityID: Int] = [:]
    var choicePeople: [EntityID: Set<String>] = [:]
    var answeringChoice: EntityID?
    let uiCards = UICardRuns()
    let pendingTaps = ChatPendingTaps()
    var confirmHeldOnAppear: EntityID?
    var signInWasNeeded: Bool?
    let usage = ChatUsage()
    let quickEntry = ChatQuickEntry()

    convenience init(ledger: Ledger, composer: ChatComposerView? = nil) throws {
        try self.init(scope: .ledger(ledger), composer: composer)
    }

    convenience init(scope: ChatScope, defaultTargetId: EntityID? = nil, composer: ChatComposerView? = nil) throws {
        #if DEBUG
        if let session = PromoChat.session(for: scope) { self.init(session: session, composer: composer); return }
        #endif
        self.init(session: try ChatSession(scope: scope, defaultTargetId: defaultTargetId), composer: composer)
    }

    init(session: ChatSession, composer: ChatComposerView? = nil) {
        self.composer = composer ?? ChatComposerView()
        if composer == nil { self.composer.placeholder = session.scope.placeholder }
        focusOnArrival = composer != nil
        self.session = session
        super.init(nibName: nil, bundle: nil)
        title = session.scope.title
        navigationItem.subtitle = session.scope.subtitle
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        try? session.store.expireGoogleContent()
        configureViews()
        quickEntry.attach(to: self)
        configureDataSource()
        bindSession()
        observe()
        usage.onLoad = { [weak self] in self?.refreshUsage() }
        usage.load(session)
        if DeveloperMode.isEnabled {
            navigationItem.rightBarButtonItem = UIBarButtonItem(
                image: UIImage(systemName: "gauge.with.dots.needle.33percent"),
                primaryAction: UIAction(title: String(localized: "Usage")) { [weak self] _ in self?.openUsage() }
            )
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setNeedsUpdateProperties()
        session.resume()
        guard session.cloud != nil else { return }
        Task { [weak self] in
            await BillingModel.shared.refresh()
            self?.setNeedsUpdateProperties()
        }
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        guard pendingSend != nil else { return }
        // Until the sent message lands in the data source, self-sizing rows leave the offset mid-history for a frame or two.
        collectionView.alpha = 0
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        OperationPresenters.register(self, conversationId: session.conversation.id)
        AIPrivacy.shared.warmUp()
        checkConsentOnArrival()
        if session.cloud != nil { Task { await PushNotifications.shared.refresh(requestPermission: true) } }
        UIView.performWithoutAnimation { mountComposer(); view.layoutIfNeeded(); scrollToBottomIfPinned() }
        if let id = revisingCard, let index = dataSource.indexPath(for: Item(id: id)) {
            revisingCard = nil
            pinnedToBottom = index.item == collectionView.numberOfItems(inSection: 0) - 1
            collectionView.scrollToItem(at: index, at: .bottom, animated: false)
        }
        if focusOnArrival { focusOnArrival = false; composer.focusInput(true) }
        finishSendAnimation()
        if let id = confirmHeldOnAppear {
            confirmHeldOnAppear = nil
            confirmHeld(id)
        }
    }

    func revise(card id: EntityID) {
        revisingCard = id
        focusOnArrival = true
        revise()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        cancelSendAnimation?()
        cancelSendAnimation = nil
        pendingSend = nil
        collectionView.alpha = 1
        refreshStatus()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        quickEntry.layout()
        updateBottomInset()
    }

    func updateBottomInset() {
        guard composer.window != nil, view.window != nil else { return }
        let composerTop = composer.convert(composer.bounds, to: view).minY - quickEntry.occupiedHeight
        jumpBottom.constant = composerTop - view.bounds.maxY - Spacing.s
        let base = max(0, view.bounds.maxY - composerTop - view.safeAreaInsets.bottom) + 8
        let naturalBottom = collectionView.contentSize.height - collectionView.bounds.height + collectionView.safeAreaInsets.bottom + base
        let bottom = base + (minimumBottomOffset.map { max(0, $0 - naturalBottom) } ?? 0)
        guard collectionView.contentInset.bottom != bottom else { return }
        let pinned = minimumBottomOffset == nil && !collectionView.isTracking && collectionView.contentOffset.y >= bottomOffset - 1
        collectionView.contentInset.bottom = bottom
        collectionView.verticalScrollIndicatorInsets.bottom = base
        if pinned, bottomOffset > collectionView.contentOffset.y { collectionView.contentOffset.y = bottomOffset }
    }

    // Offscreen rows only have estimated heights; they self-size once scrolled into view and grow contentSize, so repeat until the offset settles.
    private func scrollToBottom() {
        for _ in 0..<4 {
            let y = bottomOffset
            guard abs(collectionView.contentOffset.y - y) > 0.5 else { return }
            collectionView.preservedOffset = nil
            collectionView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
            collectionView.layoutIfNeeded()
        }
    }

    var bottomOffset: CGFloat {
        let inset = collectionView.adjustedContentInset
        return max(-inset.top, collectionView.contentSize.height - collectionView.bounds.height + inset.bottom)
    }

    private func configureViews() {
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.showsSeparators = false
        config.backgroundColor = .pageBackground
        let list = ChatCollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: config))
        collectionView = list
        list.onLayout = { [weak self] in self?.updateBottomInset() }
        collectionView.keyboardDismissMode = .interactive
        // Rows inset by the list's margins; some displays (the iPhone Duo cover screen) report none, so match the composer's inset.
        collectionView.preservesSuperviewLayoutMargins = false
        collectionView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: Spacing.l, bottom: 0, trailing: Spacing.l)
        collectionView.delegate = self
        composer.attachScrollEdge(to: collectionView)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        configureJumpButton()
        if composer.window == nil { mountComposer() }
        composer.targetMenu = nil
        composer.onTextChange = nil
        composer.onFocusChange = nil
        composer.leadingChip = nil
        composer.onAttachmentsChange = { [weak self] in self?.setNeedsUpdateProperties() }
        composer.showsAttachments = true
        composer.attachmentActions = composer.attachmentMenuActions
        composer.attachmentLabel = String(localized: "Add Attachment")
        composer.allowsFullScreen = true
        composer.placeLedgerId = { [weak self] in self?.session.scope.ledger?.id }
        composer.placeRegion = { [weak self] in
            guard let ledger = self?.session.scope.ledger else { return nil }
            return await PlaceSearch.destinationRegion(ledgerId: ledger.id, date: .now)
        }
        composer.showsLocation = true
        composer.sharesLocation = ChatLocationProvider.shared.isEnabled
        composer.onLocationChange = { ChatLocationProvider.shared.isEnabled = $0 }
        session.onLocationRequest = { [weak self] in
            guard let self else { return UserLocationContext(status: .unavailable) }
            return await ChatLocationProvider.shared.requestOnce(from: self)
        }
        composer.onSend = { [weak self] text in
            guard let self else { return }
            if editingMessage != nil { return sendEdit(text) }
            if AISource.needsSignIn, session.fakeReply == nil {
                return presentSignIn(.compose(text)) { [weak self] in
                    self?.composer.onSend?(text)
                }
            }
            // Until AI consent is known the message still flies out; it waits for the check, and a declined check leaves a red ! beside it.
            let held = session.fakeReply == nil && !AIPrivacy.shared.isAuthorized
            if send(text, images: composer.agentImages, files: composer.agentFiles, places: composer.agentPlaces, held: held) { composer.clear() }
        }
        composer.onStop = { [weak self] in self?.session.stop() }
        composer.onHeightChange = { [weak self] in self?.view.setNeedsLayout() }
        composer.onNoticeTap = { [weak self] in self?.openNotice() }
        composer.modelTitle = ""
        composer.onModelTap = nil
    }

    private func mountComposer() {
        guard composer.superview !== view else { return }
        composer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(composer)
        NSLayoutConstraint.activate(composer.readableWidth(in: view.safeAreaLayoutGuide))
        NSLayoutConstraint.activate([
            composer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
    }

    @discardableResult
    func send(_ text: String, images: [AgentImage] = [], files: [AgentFile] = [], places: [Candidate] = [], sources: [SharedSource] = [],
              answer: ChoiceAnswer? = nil, held: Bool = false) -> Bool {
        do {
            let plain = images.isEmpty && files.isEmpty && places.isEmpty && sources.isEmpty && answer == nil
            let id = try startMessage(text, images: images, files: files, places: places, sources: sources, answer: answer,
                                      origin: plain ? composer.sendOrigin() : nil, held: held)
            pinnedToBottom = true
            if held { confirmHeld(id) }
            return true
        } catch {
            let alert = UIAlertController(title: String(localized: "Couldn't send"), message: NetworkFailure.message(error), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
            return false
        }
    }

    // held: the consent check hasn't allowed AI yet, so the message is kept and flies out now; confirmHeld starts its turn.
    @discardableResult
    func startMessage(_ text: String, images: [AgentImage] = [], files: [AgentFile] = [], places: [Candidate] = [], sources: [SharedSource] = [],
                      answer: ChoiceAnswer? = nil, origin: ChatSendOrigin? = nil, held: Bool = false) throws -> EntityID {
        loadViewIfNeeded()
        minimumBottomOffset = nil
        // The runner can announce thinking synchronously, before the user row is observed.
        startingSend = true
        defer { startingSend = false }
        let id = held ? try session.hold(text, images: images, files: files, places: places, sources: sources)
            : try session.send(text, images: images, files: files, places: places, sources: sources, answer: answer)
        if let origin {
            // A send from another screen lands while this chat is pushed; the arc doubles as the page transition.
            pendingSend = (id, origin, view.window == nil)
        }
        pinnedToBottom = true
        return id
    }

    func finishSendAnimation() {
        guard view.window != nil, let (id, origin, arcs) = pendingSend,
              let index = dataSource.indexPath(for: Item(id: id)) else { return }
        collectionView.layoutIfNeeded()
        updateBottomInset()
        let start = collectionView.contentOffset
        scrollToBottom()
        collectionView.layoutIfNeeded()
        collectionView.alpha = 1
        guard collectionView.cellForItem(at: index) != nil else { return }
        pendingSend = nil
        cancelSendAnimation = flySend(origin, into: collectionView, at: index, risingFrom: start, arcs: arcs) { [weak self] in
            self?.cancelSendAnimation = nil
            self?.refreshStatus()
            self?.followReply()
        }
        if cancelSendAnimation == nil { refreshStatus() }
    }

    private func configureDataSource() {
        let user = userRegistration()
        let assistant = assistantRegistration()
        let proposal = proposalConfigure()
        let ledgerProposal = ledgerProposalConfigure()
        let reference = referenceRegistration()
        let status = statusRegistration()
        let divider = UICollectionView.CellRegistration<UICollectionViewListCell, Message> { cell, _, _ in
            cell.contentConfiguration = UIHostingConfiguration { CompactionDividerView() }
        }
        let plans = planProposalConfigure()
        let planChanges = planChangesConfigure()
        let repayment = repaymentConfigure()
        let failed = failedRegistration()
        let configures: [MessageKind: CardConfigure] = [.ledgerProposal: ledgerProposal, .proposal: proposal, .expenseChanges: expenseChangesConfigure(), .expenseBackfill: expenseBackfillConfigure(), .repayment: repayment, .planProposal: plans, .planChanges: planChanges,
                                                       .booking: bookingConfigure(), .nearbyResult: nearbyConfigure(), .weatherNotice: weatherConfigure(),
                                                       .choice: choiceConfigure(), .openScreen: openScreenConfigure(), .settingsChange: settingsChangeConfigure(),
                                                       .importProposal: importProposalConfigure(), .feedback: feedbackConfigure(),
                                                       .actionProposal: actionProposalConfigure(), .uiCard: uiCardConfigure(),
                                                       .operationDone: operationDoneConfigure(), .operationProposal: operationProposalConfigure()]
        // Drafts keep one registration so every streamed frame reconfigures the same cell and its height animates.
        let draft = UICollectionView.CellRegistration<UICollectionViewListCell, Message> { [unowned self] cell, path, message in
            configures[message.kind]?(cell, path, message)
            cell.firstSubview(of: CardHeaderView.self)?.running = session.draftTool.flatMap { AgentStatus.tool($0).title }
        }
        let memory = memoryCardRegistration()
        let cards = configures.mapValues { UICollectionView.CellRegistration(handler: $0) }
            .merging([.compaction: divider, .memoryWritten: memory, .memoryUsed: memory]) { card, _ in card }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [unowned self] collectionView, indexPath, item in
            let cell = dequeue(collectionView, indexPath, item)
            (cell as? UICollectionViewListCell)?.backgroundConfiguration = .clear()
            cell.backgroundColor = .clear
            let queued = shownQueued.first { $0.id == item.id }
            let pending = messages[item.id]?.proposalState == .pending || (item == Self.statusItem && session.draftCard != nil) || queued != nil
            let kind = messages[item.id]?.kind ?? (item == Self.statusItem ? session.draftCard?.kind : queued?.kind)
            cell.contentView.isUserInteractionEnabled = Self.takesTaps(kind, pending: pending, readOnly: isReadOnlyLedger)
            // A card the status bubble is still growing into stays hidden under the morph, also when a streamed frame reconfigures it.
            cell.contentView.alpha = item == Self.statusItem && morphingStatus ? 0 : isDimmedForEdit(item.id) ? 0.35 : 1
            return cell
        }
        func dequeue(_ collectionView: UICollectionView, _ indexPath: IndexPath, _ item: Item) -> UICollectionViewCell {
            if item == Self.referenceItem {
                return collectionView.dequeueConfiguredReusableCell(using: reference, for: indexPath, item: item)
            }
            if item == Self.statusItem {
                if case .drafting(let message) = shownStatus {
                    return collectionView.dequeueConfiguredReusableCell(using: draft, for: indexPath, item: message)
                }
                return collectionView.dequeueConfiguredReusableCell(using: status, for: indexPath, item: item)
            }
            if let queued = shownQueued.first(where: { $0.id == item.id }) {
                return collectionView.dequeueConfiguredReusableCell(using: draft, for: indexPath, item: queued)
            }
            guard let message = messages[item.id] else { return UICollectionViewCell() }
            if let card = cards[message.kind] {
                return collectionView.dequeueConfiguredReusableCell(using: card, for: indexPath, item: message)
            }
            switch (message.role, message.status) {
            case (.user, _):
                return collectionView.dequeueConfiguredReusableCell(using: user, for: indexPath, item: message)
            case (.assistant, .failed):
                return collectionView.dequeueConfiguredReusableCell(using: failed, for: indexPath, item: message)
            case (.assistant, _):
                return collectionView.dequeueConfiguredReusableCell(using: assistant, for: indexPath, item: (message, item.bubble))
            }
        }
    }

    private var canFollowReply: Bool {
        cancelSendAnimation == nil && pendingSend == nil && pinnedToBottom &&
            !collectionView.isTracking && !collectionView.isDecelerating
    }

    // Move the viewport while the inserted rows animate. A tall card starts at its
    // heading and leaves automatic following off until the reader returns to the end.
    func followReply(card: Item? = nil) {
        guard canFollowReply else { return }
        collectionView.layoutIfNeeded()
        updateBottomInset()
        var target = bottomOffset
        if let card, let path = dataSource.indexPath(for: card),
           let frame = collectionView.layoutAttributesForItem(at: path)?.frame {
            let inset = collectionView.adjustedContentInset
            if frame.height > collectionView.bounds.height - inset.top - inset.bottom {
                target = max(collectionView.contentOffset.y, frame.minY - inset.top)
                pinnedToBottom = false
            }
        }
        guard target > collectionView.contentOffset.y + 0.5 else { return }
        collectionView.preservedOffset = nil
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.3, delay: 0,
                       options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]) {
            self.collectionView.contentOffset.y = target
        }
    }

    func scrollToBottomIfPinned() {
        guard canFollowReply else { return }
        updateBottomInset()
        scrollToBottom()
    }

    func retainVisibleBottom() {
        guard view.window != nil, !dataSource.snapshot().itemIdentifiers.isEmpty else { return }
        // Consecutive snapshots can arrive before layout restores the offset. Reuse the
        // original reading position instead of capturing UIKit's intermediate adjustment.
        let offset = collectionView.preservedOffset ?? collectionView.contentOffset
        minimumBottomOffset = max(minimumBottomOffset ?? offset.y, offset.y)
        if !collectionView.isDragging, !collectionView.isDecelerating {
            collectionView.preservedOffset = offset
        }
    }
}

typealias CardConfigure = (UICollectionViewListCell, IndexPath, Message) -> Void

struct MemberNotInLedger: LocalizedError {
    var name: String
    var ledger: String
    var errorDescription: String? { String(localized: "\(name) isn't in \(ledger). Pick another ledger or ask Musubi to change it.") }
}

extension ChatViewController: UICollectionViewDelegate {
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        collectionView.preservedOffset = nil
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath) == Self.referenceItem
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let open = navigationController?.viewControllers.last { $0 !== self && ($0 as? ChatViewController).map { $0.session.scope.ledger == nil } == true }
        if let open { navigationController?.popToViewController(open, animated: true); return }
        guard let chat = try? ChatViewController(scope: .home) else { return }
        navigationController?.pushViewController(chat, animated: true)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView.isDragging || scrollView.isDecelerating {
            let distance = scrollView.contentSize.height - scrollView.bounds.height - scrollView.contentOffset.y + scrollView.adjustedContentInset.bottom
            pinnedToBottom = distance < 24
        }
        updateJumpButton()
    }

    // Offscreen rows only have estimated heights, so the animated jump can stop short of the real bottom.
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        scrollToBottomIfPinned()
    }
}

final class ChatCollectionView: UICollectionView {
    var onLayout: (() -> Void)?
    var preservedOffset: CGPoint?

    override func action(for layer: CALayer, forKey event: String) -> (any CAAction)? {
        // Self-sizing cells may animate scroll bounds even when the final offset is unchanged.
        // Keep the viewport still while allowing the cells' own height animations.
        if event == "bounds", preservedOffset != nil { return NSNull() }
        return super.action(for: layer, forKey: event)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        UIView.performWithoutAnimation {
            onLayout?()
            if let preservedOffset, !isDragging, !isDecelerating {
                setContentOffset(preservedOffset, animated: false)
            }
        }
    }
}
