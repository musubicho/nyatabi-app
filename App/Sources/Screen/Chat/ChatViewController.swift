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
    private let jumpButton = UIButton(configuration: .glass())
    private var jumpBottom: NSLayoutConstraint!
    var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    let composer: ChatComposerView
    var pendingSend: (id: EntityID, origin: ChatSendOrigin, arcs: Bool)?
    var cancelSendAnimation: (() -> Void)?
    private var focusOnArrival: Bool
    private var revisingCard: EntityID?
    var pinnedToBottom = true
    // Keep the occupied viewport when a status row disappears or a card contracts. Released by the next user turn.
    var minimumBottomOffset: CGFloat?
    var placeLookups: [EntityID: PlaceLookup] = [:]
    var planRoutes: [EntityID: PlanRouteModel] = [:]
    var placeOverrides: [EntityID: ProposalPlaceChoice] = [:]
    var planOverrides: [EntityID: ProposalPlanChoice] = [:]
    var cardErrors: [EntityID: String] = [:]
    var memoryCards: [EntityID: MemoryCardState] = [:]
    var acceptingProposal: EntityID?
    var images: [EntityID: [BubblePhoto]] = [:]
    var shownStatus: AgentStatus?
    var shownContinuing = false
    let usage = ChatUsage()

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
        configureViews()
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

    private func openUsage() {
        navigationController?.pushViewController(
            ConversationUsageViewController(session: session, messages: Array(messages.values)), animated: true
        )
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
        if session.cloud != nil { Task { await PushNotifications.shared.refresh(requestPermission: true) } }
        UIView.performWithoutAnimation { mountComposer(); view.layoutIfNeeded(); scrollToBottomIfPinned() }
        if let id = revisingCard, let index = dataSource.indexPath(for: Item(id: id)) {
            revisingCard = nil
            pinnedToBottom = index.item == collectionView.numberOfItems(inSection: 0) - 1
            collectionView.scrollToItem(at: index, at: .bottom, animated: false)
        }
        if focusOnArrival { focusOnArrival = false; composer.focusInput(true) }
        finishSendAnimation()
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
        updateBottomInset()
    }

    func updateBottomInset() {
        guard composer.window != nil, view.window != nil else { return }
        let composerTop = composer.convert(composer.bounds, to: view).minY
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

    private var bottomOffset: CGFloat {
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
                return presentSignIn(.compose(text), onManual: nil) { [weak self] in
                    self?.composer.onSend?(text)
                }
            }
            if session.fakeReply != nil {
                if send(text, images: composer.agentImages, places: composer.agentPlaces) { composer.clear() }
            } else {
                withAIConsent { [self] in
                    if send(text, images: composer.agentImages, places: composer.agentPlaces) { composer.clear() }
                }
            }
        }
        composer.onStop = { [weak self] in self?.session.stop() }
        composer.onHeightChange = { [weak self] in self?.view.setNeedsLayout() }
        composer.onNoticeTap = { [weak self] in self?.openNotice() }
        composer.modelTitle = ""
        composer.onModelTap = nil
    }

    private func configureJumpButton() {
        jumpButton.configuration?.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(textStyle: .body, scale: .medium))
        jumpButton.configuration?.cornerStyle = .capsule
        jumpButton.accessibilityLabel = String(localized: "Scroll to Bottom")
        jumpButton.accessibilityIdentifier = "chat-scroll-bottom"
        jumpButton.alpha = 0
        jumpButton.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        jumpButton.addAction(UIAction { [weak self] _ in self?.jumpToBottom() }, for: .primaryActionTriggered)
        jumpButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(jumpButton)
        jumpBottom = jumpButton.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        NSLayoutConstraint.activate([jumpButton.centerXAnchor.constraint(equalTo: view.centerXAnchor), jumpBottom])
    }

    private func jumpToBottom() {
        pinnedToBottom = true
        updateBottomInset()
        collectionView.preservedOffset = nil
        collectionView.setContentOffset(CGPoint(x: 0, y: bottomOffset), animated: true)
    }

    func updateJumpButton() {
        let distance = bottomOffset - collectionView.contentOffset.y
        let shows = !pinnedToBottom && distance > collectionView.bounds.height / 4
        guard shows != (jumpButton.alpha > 0) else { return }
        jumpButton.isUserInteractionEnabled = shows
        UIView.animate(springDuration: 0.3, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.jumpButton.alpha = shows ? 1 : 0
            self.jumpButton.transform = shows ? .identity : CGAffineTransform(scaleX: 0.8, y: 0.8)
        }
    }

    private func mountComposer() {
        guard composer.superview !== view else { return }
        composer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(composer)
        NSLayoutConstraint.activate([
            composer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            composer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            composer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
    }

    @discardableResult
    func send(_ text: String, images: [AgentImage] = [], places: [Candidate] = [], sources: [SharedSource] = []) -> Bool {
        do {
            try startMessage(text, images: images, places: places, sources: sources,
                             origin: images.isEmpty && places.isEmpty && sources.isEmpty ? composer.sendOrigin() : nil)
            pinnedToBottom = true
            return true
        } catch {
            let alert = UIAlertController(title: String(localized: "Couldn't send"), message: NetworkFailure.message(error), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
            return false
        }
    }

    func startMessage(_ text: String, images: [AgentImage] = [], places: [Candidate] = [], sources: [SharedSource] = [], origin: ChatSendOrigin? = nil) throws {
        loadViewIfNeeded()
        minimumBottomOffset = nil
        let id = try session.send(text, images: images, places: places, sources: sources)
        if let origin {
            // A send from another screen lands while this chat is pushed; the arc doubles as the page transition.
            pendingSend = (id, origin, view.window == nil)
            refreshStatus()
        }
        pinnedToBottom = true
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
        guard let cell = collectionView.cellForItem(at: index) else { return }
        pendingSend = nil
        cancelSendAnimation = animateMessageSend(from: origin, to: cell.contentView, arcs: arcs) { [weak self] in
            self?.cancelSendAnimation = nil
            self?.refreshStatus()
            self?.scrollToBottomIfPinned()
        }
        if cancelSendAnimation == nil { return refreshStatus() }
        // The list rises on the bubble's spring from where it was; a long way down still jumps.
        let end = collectionView.contentOffset
        guard !arcs, end.y - start.y < collectionView.bounds.height / 2 else { return }
        collectionView.contentOffset = start
        UIView.animate(springDuration: ChatRiseCurve.perceptualDuration, bounce: ChatRiseCurve.bounce, options: [.allowUserInteraction]) {
            self.collectionView.contentOffset = end
        }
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
        let execution = executionRegistration()
        let configures: [MessageKind: CardConfigure] = [.ledgerProposal: ledgerProposal, .proposal: proposal, .repayment: repayment, .planProposal: plans, .planChanges: planChanges, .booking: bookingConfigure()]
        // Drafts keep one registration so the empty card, every streamed frame and the first content reconfigure the same cell and its height animates.
        let draft = UICollectionView.CellRegistration<UICollectionViewListCell, Message> { cell, path, message in
            if message.payload == nil { cell.contentConfiguration = DraftShellConfiguration() } else { configures[message.kind]?(cell, path, message) }
        }
        let memory = memoryCardRegistration()
        let cards = configures.mapValues { UICollectionView.CellRegistration(handler: $0) }
            .merging([.executionLocation: execution, .compaction: divider, .memoryWritten: memory, .memoryUsed: memory]) { card, _ in card }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [unowned self] collectionView, indexPath, item in
            let cell = dequeue(collectionView, indexPath, item)
            (cell as? UICollectionViewListCell)?.backgroundConfiguration = .clear()
            cell.backgroundColor = .clear
            let pending = messages[item.id]?.proposalState == .pending || (item == Self.statusItem && session.draftCard != nil)
            cell.contentView.isUserInteractionEnabled = !(pending && isReadOnlyLedger)
            cell.contentView.alpha = isDimmedForEdit(item.id) ? 0.35 : 1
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

    func scrollToBottomIfPinned() {
        guard cancelSendAnimation == nil, pendingSend == nil, pinnedToBottom else { return }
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
        let open = navigationController?.viewControllers.last { ($0 as? ChatViewController)?.session.scope.ledger == nil && $0 !== self }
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
