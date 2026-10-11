import AgentClient
import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

final class ChatViewController: UIViewController {
    private enum Section { case main }
    private struct Item: Hashable {
        var id: EntityID
        var bubble = 0
    }
    private static let referenceItem = Item(id: EntityID(rawValue: 0))
    private static let statusItem = Item(id: EntityID(rawValue: 1))
    enum PlaceLookup { case searching, candidates([Candidate]) }

    let session: ChatSession
    private(set) var messages: [EntityID: Message] = [:]
    var editingMessage: Message?
    var draftBeforeEdit = ""
    var attachmentsBeforeEdit: [ComposerAttachment] = []
    var selectionBeforeEdit = NSRange(location: 0, length: 0)
    private var observation: AnyDatabaseCancellable?
    private var ledgerObservation: AnyDatabaseCancellable?
    private var collectionView: ChatCollectionView!
    private let jumpButton = UIButton(configuration: .glass())
    private var jumpBottom: NSLayoutConstraint!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    let composer: ChatComposerView
    private var pendingSend: (id: EntityID, origin: ChatSendOrigin, arcs: Bool)?
    private var cancelSendAnimation: (() -> Void)?
    private var focusOnArrival: Bool
    private var revisingCard: EntityID?
    var pinnedToBottom = true
    // Keep the occupied viewport when a status row disappears or a card contracts. Released by the next user turn.
    private var minimumBottomOffset: CGFloat?
    var placeLookups: [EntityID: PlaceLookup] = [:]
    var planRoutes: [EntityID: PlanRouteModel] = [:]
    var placeOverrides: [EntityID: ProposalPlaceChoice] = [:]
    var planOverrides: [EntityID: ProposalPlanChoice] = [:]
    var cardErrors: [EntityID: String] = [:]
    var memoryCards: [EntityID: MemoryCardState] = [:]
    private var acceptingProposal: EntityID?
    private var images: [EntityID: [BubblePhoto]] = [:]
    private var shownStatus: AgentStatus?
    private var shownContinuing = false
    private let usage = ChatUsage()

    convenience init(ledger: Ledger, composer: ChatComposerView? = nil) throws {
        try self.init(scope: .ledger(ledger), composer: composer)
    }

    convenience init(scope: ChatScope, defaultTargetId: EntityID? = nil, composer: ChatComposerView? = nil) throws {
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
                image: MusubiIcon.glyph(for: "gauge.with.dots.needle.33percent", side: 18),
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

    private func updateBottomInset() {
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

    private func updateJumpButton() {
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

    private func finishSendAnimation() {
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
        let user = UICollectionView.CellRegistration<UICollectionViewListCell, Message> { [unowned self] cell, _, message in
            let photos = userImages(message.id)
            cell.contentConfiguration = UIHostingConfiguration {
                UserBubbleView(text: message.text, photos: photos, places: message.places, sources: message.sources, isEditing: editingMessage?.id == message.id,
                               menuActions: { [weak self] in self?.turnActions(for: message.id) ?? [] },
                               onRetryPhotos: { [weak self] in self?.retryPhotos(message.id) },
                               photoAnchor: { ChatMedia.id(message.id, $0) },
                               onOpenPhoto: { [weak self] in self?.openPhoto($0, in: message.id) },
                               onOpenPlaces: { [weak self] in self?.openPlaces($0) })
            }.margins(.vertical, 2)
        }
        let assistant = UICollectionView.CellRegistration<UICollectionViewListCell, (Message, Int)> { [unowned self] cell, _, item in
            let (message, index) = item
            let segments = message.segments
            let reply = index == segments.count - 1 ? usage.shown[message.id] : nil
            cell.contentConfiguration = UIHostingConfiguration {
                VStack(alignment: .leading, spacing: 0) {
                    AssistantBubbleView(text: segments.indices.contains(index) ? segments[index] : "", isFirst: index == 0, isLast: index == segments.count - 1)
                    if let reply { UsageStrip(reply: reply) { [weak self] in self?.presentReplyUsage(reply) } }
                }
            }.margins(.vertical, 2)
        }
        let proposal: CardConfigure = { [unowned self] cell, _, message in
            let target = session.targetLedger(for: message)
            let preview = (target.map { ProposalPreview.make(payload: message.payload, createdAt: message.createdAt, ledger: $0, store: session.store, expenseId: message.expenseId, drafting: message.proposalState == .drafting) }
                ?? .failure(ProposalError.ledgerUnavailable))
                .mapError { error -> Error in
                    guard session.scope.ledger == nil, let target, case ProposalError.unknownMember(let name) = error else { return error }
                    return MemberNotInLedger(name: name, ledger: target.name)
                }
            let occurredAt = (try? preview.get())?.occurredAt ?? message.createdAt
            let chip = session.scope.ledger == nil && message.proposalState == .pending
            let options = chip ? activeLedgers() : []
            cell.contentConfiguration = ProposalCardConfiguration(
                id: message.id, readOnly: isReadOnlyLedger, state: message.proposalState ?? .dismissed, preview: preview,
                placeRow: placeRow(for: message, occurredAt: occurredAt),
                planRow: planRow(for: message, ledger: target, occurredAt: occurredAt),
                target: target, targetOptions: options, showsTarget: chip, accepting: acceptingProposal == message.id,
                onAccept: { [weak self] in self?.accept(message) },
                onDismiss: { [weak self] in self?.session.dismiss(message) },
                onOpen: { [weak self] in self?.openExpense(message.expenseId, ledgerId: target?.id) },
                onSelectPlace: { [weak self] candidate in self?.selectPlace(candidate, for: message) },
                onSelectPlan: { [weak self] plan in self?.selectPlan(plan, for: message) },
                onRetarget: { [weak self] ledger in self?.retarget(message, to: ledger) })
        }
        let ledgerProposal: CardConfigure = { [unowned self] cell, _, message in
            let proposal = try? LedgerProposal.decode(message.payload ?? "")
            let profile = try? session.store.profile()
            let created = message.proposalState == .accepted ? session.targetLedger(for: message) : nil
            cell.contentConfiguration = LedgerProposalCardConfiguration(
                id: message.id, state: message.proposalState ?? .dismissed, proposal: proposal,
                myName: profile?.displayName, myAvatar: profile?.avatar, created: created,
                onAccept: { [weak self] in self?.acceptLedger(message, proposal: proposal) },
                onRevise: { [weak self] in self?.revise() },
                onOpen: { [weak self] in created.map { self?.openLedger($0) } })
        }
        let reference = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, _ in
            let day = session.conversation.referenceUntil.map { " · " + ExpenseDates.day($0) } ?? ""
            cell.contentConfiguration = UIHostingConfiguration {
                Label("Quoting home chat\(day) ›", musubi: "arrow.uturn.backward", size: 16, monochrome: true)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Spacing.m)
                    .frame(height: 30)
                    .background(Color.cardBackground, in: Capsule())
                    .frame(maxWidth: .infinity)
            }
        }
        let status = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, _ in
            let status = shownStatus ?? .thinking
            if case .thinking = status {
                cell.contentConfiguration = TypingBubbleConfiguration()
            } else {
                cell.contentConfiguration = UIHostingConfiguration { AgentStatusView(status: status) }.margins(.vertical, 2)
            }
        }
        let divider = UICollectionView.CellRegistration<UICollectionViewListCell, Message> { cell, _, _ in
            cell.contentConfiguration = UIHostingConfiguration { CompactionDividerView() }
        }
        let plans = planProposalConfigure()
        let planChanges = planChangesConfigure()
        let repayment: CardConfigure = { [unowned self] cell, _, message in
            let participants = session.targetLedger(for: message).flatMap { try? session.store.participants(ledgerId: $0.id) } ?? []
            let resolved = Result { try RepaymentProposal.decode(message.payload ?? "").resolve(participants: participants.map { ($0.id, $0.name) }) }
            let names = Dictionary(uniqueKeysWithValues: participants.map { ($0.id, $0.name) })
            cell.contentConfiguration = RepaymentCardConfiguration(
                id: message.id, readOnly: isReadOnlyLedger, state: message.proposalState ?? .dismissed, repayment: resolved, names: names,
                accepting: acceptingProposal == message.id,
                onAccept: { [weak self] in self?.accept(message) },
                onDismiss: { [weak self] in self?.session.dismiss(message) })
        }
        let failed = UICollectionView.CellRegistration<UICollectionViewListCell, Message> { [unowned self] cell, _, message in
            cell.contentConfiguration = UIHostingConfiguration {
                FailedMessageView(segments: message.segments, error: message.error ?? String(localized: "Failed")) { [weak self] in
                    self?.withAIConsent { [weak self] in
                        if message.error == "executionExpired" { self?.sendAgain(); return }
                        do { try self?.session.retry(message) }
                        catch {
                            let alert = UIAlertController(title: String(localized: "Couldn't retry"), message: NetworkFailure.message(error), preferredStyle: .alert)
                            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                            self?.present(alert, animated: true)
                        }
                    }
                }
            }.margins(.vertical, 2)
        }
        let execution = UICollectionView.CellRegistration<UICollectionViewListCell, Message> { [unowned self] cell, _, message in
            let boundary = try? JSONDecoder().decode(AgentExecutionBoundary.self, from: Data((message.payload ?? "").utf8))
            let server = boundary?.location == "server"
            let history = ["search_chat_history", "read_chat_history"].contains(boundary?.toolName ?? "")
            cell.contentConfiguration = UIHostingConfiguration {
                ExecutionLocationMessageView(server: server, history: history, continuing: session.isContinuing) { [weak self] in
                    self?.withAIConsent { [weak self] in
                        do { try self?.session.retry(message) }
                        catch { Self.showContinueFailure(NetworkFailure.message(error)) }
                    }
                } onCancel: { [weak self] in self?.session.stop() }
            }.margins(.vertical, 8)
        }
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

    private func openPlaces(_ places: [Candidate]) {
        composer.placesPicker.show(places)
    }

    private func bindSession() {
        session.onStreamingStateChange = { [weak self] in
            guard let self else { return }
            composer.isStreaming = session.isStreaming
            usage.streamingChanged(session)
            if shownContinuing != session.isContinuing {
                shownContinuing = session.isContinuing
                reconfigure(kind: .executionLocation)
            }
            setNeedsUpdateProperties()
            refreshStatus()
        }
        session.onConversationChange = { [weak self] in
            self?.observation = nil
            self?.observe()
            if let self { usage.load(session) }
        }
        session.onContinueFailure = { Self.showContinueFailure($0) }
        session.onRunError = { [weak self] message in
            let alert = UIAlertController(title: String(localized: "Couldn't save"), message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            self?.present(alert, animated: true)
        }
    }

    private func observe() {
        let store = session.store
        if let ledger = session.scope.ledger {
            ledgerObservation = ValueObservation.tracking { db in
                try LedgerStore.isLedgerReadOnly(db, ledgerId: ledger.id)
            }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] _ in
                guard let self else { return }
                setNeedsUpdateProperties()
                var snapshot = dataSource.snapshot()
                snapshot.reconfigureItems(snapshot.itemIdentifiers)
                dataSource.apply(snapshot, animatingDifferences: false)
            }
        }
        observation = store.observeMessages(conversationId: session.conversation.id).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] messages in
            self?.apply(messages)
        }
    }

    private func apply(_ list: [Message]) {
        let previous = messages
        let offset = collectionView.preservedOffset?.y ?? collectionView.contentOffset.y
        let settling = list.filter { previous[$0.id]?.proposalState == .pending && $0.proposalState != .pending }.compactMap { message in
            dataSource.indexPath(for: Item(id: message.id)).flatMap { collectionView.layoutAttributesForItem(at: $0)?.frame }.map { (Item(id: message.id), $0) }
        }
        retainVisibleBottom()
        let followsReply = list.contains { previous[$0.id] == nil || previous[$0.id]?.text != $0.text }
        messages = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        // Swap the draft for the stored card in one snapshot so the list never shows both or neither.
        let handOff = session.draftCard.flatMap { draft in list.first { $0.kind == draft.kind && previous[$0.id]?.kind != draft.kind } }
        let frozen = handOff.flatMap { _ in dataSource.indexPath(for: Self.statusItem) }
            .flatMap { collectionView.cellForItem(at: $0)?.firstSubview(of: ChatCardView.self)?.freeze() }
        if let handOff {
            adoptDraftRoute(handOff)
            session.handOffDraft()
        }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.main])
        if session.conversation.referenceConversationId != nil { snapshot.appendItems([Self.referenceItem]) }
        snapshot.appendItems(list.flatMap(items))
        let status = visibleStatus
        if status != nil { snapshot.appendItems([Self.statusItem]) }
        if status != shownStatus, shownStatus != nil, status != nil {
            if Self.statusCard(status) == Self.statusCard(shownStatus) { snapshot.reconfigureItems([Self.statusItem]) } else { snapshot.reloadItems([Self.statusItem]) }
        }
        shownStatus = status
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        var reload: [Item] = []
        var reconfigure: [Item] = []
        let usageChanged = usage.refresh(messages, streaming: session.isStreaming)
        for message in list {
            guard previous[message.id] != message || usageChanged.contains(message.id) else { continue }
            let shown = items(message).filter(existing.contains)
            if previous[message.id].map(cellKind) != cellKind(message) { reload += shown } else { reconfigure += shown }
        }
        snapshot.reloadItems(reload)
        snapshot.reconfigureItems(reconfigure)
        let animated = handOff == nil && view.window != nil && pendingSend == nil && cancelSendAnimation == nil
        let update = { [self] in
            dataSource.apply(snapshot, animatingDifferences: animated) { [weak self] in
                if followsReply { self?.scrollToBottomIfPinned() }
                self?.finishSendAnimation()
                self?.updateJumpButton()
            }
        }
        if animated, !settling.isEmpty {
            settle(settling, from: offset, update: update)
        } else {
            update()
        }
        if let handOff, let path = dataSource.indexPath(for: Item(id: handOff.id)) {
            collectionView.layoutIfNeeded()
            collectionView.cellForItem(at: path)?.firstSubview(of: ChatCardView.self)?.shine(revealing: frozen)
        }
    }

    // Height, scroll position and the content swap of a confirmed or dismissed card share one spring; the list update
    // inherits the enclosing animation's timing, so the card and the viewport move on the same curve.
    private func settle(_ cards: [(Item, CGRect)], from offset: CGFloat, update: () -> Void) {
        let outgoing = cards.compactMap { item, _ -> (Item, UICollectionViewCell, UIView)? in
            guard let path = dataSource.indexPath(for: item), let cell = collectionView.cellForItem(at: path),
                  let image = cell.contentView.snapshotView(afterScreenUpdates: false) else { return nil }
            return (item, cell, image)
        }
        var fading: [(UICollectionViewCell, UIView)] = []
        UIView.animate(springDuration: 0.45, bounce: 0, options: [.allowUserInteraction]) {
            update()
            collectionView.layoutIfNeeded()
            for (item, cell, image) in outgoing {
                guard let path = dataSource.indexPath(for: item), collectionView.cellForItem(at: path) === cell else { continue }
                UIView.performWithoutAnimation {
                    cell.clipsToBounds = true
                    cell.addSubview(image)
                    cell.contentView.alpha = 0
                }
                image.alpha = 0
                cell.contentView.alpha = 1
                fading.append((cell, image))
            }
            followBottomEdge(of: cards, from: offset)
        } completion: { _ in
            for (cell, image) in fading {
                image.removeFromSuperview()
                cell.clipsToBounds = false
            }
        }
    }

    // A card taller than the screen is confirmed from its bottom edge. Keeping its top still would leave the collapsed
    // card above the viewport, so the offset moves up by the shrink.
    private func followBottomEdge(of cards: [(Item, CGRect)], from offset: CGFloat) {
        let top = offset + collectionView.adjustedContentInset.top
        let shrink = cards.reduce(CGFloat(0)) { sum, card in
            guard card.1.minY < top, let path = dataSource.indexPath(for: card.0),
                  let frame = collectionView.layoutAttributesForItem(at: path)?.frame else { return sum }
            return sum + max(0, card.1.height - frame.height)
        }
        guard shrink > 0 else { return }
        let target = max(-collectionView.adjustedContentInset.top, offset - shrink)
        collectionView.preservedOffset = nil
        minimumBottomOffset = target
        collectionView.contentOffset.y = target
        updateBottomInset()
    }

    func planCard(_ id: EntityID) -> PlanProposalCardContentView? {
        collectionView.visibleCells.lazy.compactMap { $0.firstSubview(of: PlanProposalCardContentView.self) }.first { $0.current.id == id }
    }

    private func refreshUsage() {
        var snapshot = dataSource.snapshot()
        let changed = usage.refresh(messages, streaming: session.isStreaming).compactMap { messages[$0] }
            .flatMap(items).filter { snapshot.indexOfItem($0) != nil }
        guard !changed.isEmpty else { return }
        retainVisibleBottom()
        snapshot.reconfigureItems(changed)
        // Usage is metadata, not new reply content. Keep the reading position when it arrives.
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private var visibleStatus: AgentStatus? {
        pendingSend == nil && cancelSendAnimation == nil ? session.status : nil
    }

    private func refreshStatus() {
        let status = visibleStatus
        if Self.statusCard(status) == nil { planRoutes[Message.draftId] = nil }
        var snapshot = dataSource.snapshot()
        guard status != shownStatus, snapshot.numberOfSections > 0 else { return }
        retainVisibleBottom()
        switch (shownStatus, status) {
        case (nil, .some): snapshot.appendItems([Self.statusItem])
        case (.some, nil): snapshot.deleteItems([Self.statusItem])
        default:
            if Self.statusCard(status) == Self.statusCard(shownStatus) { snapshot.reconfigureItems([Self.statusItem]) } else { snapshot.reloadItems([Self.statusItem]) }
        }
        let grows = Self.statusCard(status) != nil && Self.statusCard(shownStatus) != nil && view.window != nil
        let opensCard = Self.statusCard(status) != nil && shownStatus != nil && Self.statusCard(shownStatus) == nil && view.window != nil
        let bubble = opensCard && !UIAccessibility.isReduceMotionEnabled
            ? dataSource.indexPath(for: Self.statusItem)
                .flatMap { collectionView.cellForItem(at: $0)?.firstSubview(of: TypingBubbleView.self) }
                .map { $0.convert($0.bounds, to: collectionView) }
            : nil
        shownStatus = status
        dataSource.apply(snapshot, animatingDifferences: grows || opensCard) { [weak self] in
            if status != nil, !grows, !opensCard { self?.scrollToBottomIfPinned() }
        }
        if let bubble, let path = dataSource.indexPath(for: Self.statusItem), let cell = collectionView.cellForItem(at: path) {
            TypingBubbleView.morph(from: bubble, into: cell, in: collectionView) { self.scrollToBottomIfPinned() }
        } else if grows || opensCard {
            // The card grows over the list's update animation; scrolling in its completion would jump the history up at once.
            UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]) {
                self.scrollToBottomIfPinned()
            }
        }
    }

    private static func statusCard(_ status: AgentStatus?) -> String? {
        guard case .drafting = status else { return nil }
        return "draft"
    }

    private func items(_ message: Message) -> [Item] {
        guard message.role == .assistant, message.kind == .text, message.status != .failed else { return [Item(id: message.id)] }
        return message.segments.indices.map { Item(id: message.id, bubble: $0) }
    }

    private func userImages(_ messageId: EntityID) -> [BubblePhoto] {
        if let cached = images[messageId] { return cached }
        let photos = bubblePhotos(messageId)
        images[messageId] = photos
        return photos
    }

    private func bubblePhotos(_ messageId: EntityID) -> [BubblePhoto] {
        ((try? session.store.messagePhotos(messageId: messageId)) ?? []).map { photo in
            if photo.removed { return .removed }
            return photo.data.flatMap(UIImage.init(data:)).map(BubblePhoto.image) ?? .unavailable
        }
    }

    private func openPhoto(_ index: Int, in messageId: EntityID) {
        let store = session.store
        let turns = messages.values.filter { $0.role == .user }
            .sorted { ($0.createdAt, $0.id.rawValue) < ($1.createdAt, $1.id.rawValue) }
            .compactMap { ChatMedia.turn($0, store: store) }
        let items = ChatMedia.items(turns, place: title ?? "") { await ChatMedia.original($0, store: store) }
        guard let position = ChatMedia.position(of: messageId, photo: index, in: items) else { return }
        let viewer = MediaViewerController(items: items, index: position)
        viewer.sourceView = { MediaAnchors.view(for: $0.id) }
        viewer.present(from: self)
    }

    private func retryPhotos(_ messageId: EntityID) {
        images[messageId] = bubblePhotos(messageId)
        refreshPlaceRow(for: messageId)
    }

    private func cellKind(_ message: Message) -> Int {
        if message.kind == .ledgerProposal { return 5 }
        if message.kind == .proposal { return 3 }
        if message.kind == .repayment { return 4 }
        if message.kind == .planProposal { return 6 }
        if message.kind == .planChanges { return 7 }
        if message.kind == .booking { return 11 }
        if message.kind == .compaction { return 8 }
        if message.kind == .memoryWritten { return 9 }
        if message.kind == .memoryUsed { return 10 }
        return switch (message.role, message.status) {
        case (.user, _): 0
        case (.assistant, .failed): 1
        case (.assistant, _): 2
        }
    }

    private func accept(_ message: Message) {
        guard acceptingProposal == nil, let ledger = session.targetLedger(for: message) else { return }
        let candidate = decodedProposal(message)?.place.flatMap { hint in
            ProposalPlaceRow.chosen(hint: hint, candidates: placeCandidates(message), choice: placeOverrides[message.id])
        }
        acceptingProposal = message.id
        refreshPlaceRow(for: message.id)
        Task {
            defer {
                acceptingProposal = nil
                refreshPlaceRow(for: message.id)
            }
            do {
                let currency = try message.kind == .repayment
                    ? RepaymentProposal.decode(message.payload ?? "").currency
                    : ExpenseProposal.decode(message.payload ?? "").currency
                guard try await ExpenseRateCompletion.ensure(currency: currency, ledgerId: ledger.id, from: self, store: session.store) else { return }
                await session.syncCards()
                try session.accept(message, place: candidate, plan: planOverrides[message.id])
            } catch {
                showFailure(String(localized: "Couldn't record the expense"), error)
            }
        }
    }

    func decodedProposal(_ message: Message) -> ExpenseProposal? {
        guard message.kind == .proposal, let payload = message.payload else { return nil }
        return try? ExpenseProposal.decode(payload)
    }

    private func placeRow(for message: Message, occurredAt: Date) -> ProposalPlaceRow? {
        if message.proposalState == .accepted {
            guard let expenseId = message.expenseId, let place = acceptedPlace(expenseId: expenseId) else { return nil }
            let name = [place.name, place.branch].compactMap { $0 }.joined(separator: " ")
            return .fixed(name: name, subtitle: place.address)
        }
        guard let hint = decodedProposal(message)?.place else { return nil }
        if message.proposalState == .drafting { return ProposalPlaceRow(hint: hint, candidates: nil, choice: nil) }
        startPlaceSearchIfNeeded(message: message, hint: hint, occurredAt: occurredAt)
        return ProposalPlaceRow(hint: hint, candidates: placeCandidates(message), choice: placeOverrides[message.id])
    }

    private func placeCandidates(_ message: Message) -> [Candidate]? {
        guard case .candidates(let list) = placeLookups[message.id] else { return nil }
        return list
    }

    private func selectPlace(_ candidate: Candidate?, for message: Message) {
        placeOverrides[message.id] = candidate.map(ProposalPlaceChoice.candidate) ?? .declined
        refreshPlaceRow(for: message.id)
    }

    private func startPlaceSearchIfNeeded(message: Message, hint: PlaceHint, occurredAt: Date) {
        guard placeLookups[message.id] == nil else { return }
        placeLookups[message.id] = .searching
        guard let ledgerId = session.targetLedger(for: message)?.id else {
            placeLookups[message.id] = .candidates([])
            return
        }
        Task { [weak self] in
            let results = await PlaceSearch.search(hint: hint, ledgerId: ledgerId, occurredAt: occurredAt, runId: message.agentRunId)
            guard let self else { return }
            placeLookups[message.id] = .candidates(results)
            refreshPlaceRow(for: message.id)
        }
    }

    func reconfigureAll() {
        var snapshot = dataSource.snapshot()
        guard !snapshot.itemIdentifiers.isEmpty else { return }
        retainVisibleBottom()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private static func showContinueFailure(_ message: String) {
        Toast.show(String(localized: "Couldn’t continue this reply"), detail: message, style: .failure)
    }

    private func reconfigure(kind: MessageKind) {
        var snapshot = dataSource.snapshot()
        let items = snapshot.itemIdentifiers.filter { messages[$0.id]?.kind == kind }
        guard !items.isEmpty else { return }
        snapshot.reconfigureItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func refreshPlaceRow(for messageId: EntityID) {
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(Item(id: messageId)) != nil else { return }
        retainVisibleBottom()
        snapshot.reconfigureItems([Item(id: messageId)])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func acceptedPlace(expenseId: EntityID) -> Place? {
        try? session.store.writer.read { db in
            guard let expense = try Expense.fetchOne(db, key: expenseId.description), let placeId = expense.placeId else { return nil }
            return try Place.fetchOne(db, key: placeId.description)
        }
    }

    private func openExpense(_ expenseId: EntityID?, ledgerId: EntityID?) {
        guard let expenseId, let ledgerId else { return }
        let store = session.store
        let me = try? store.writer.read { db in
            try Member.filter(Column("ledgerId") == ledgerId.description && Column("actorId") == store.actorId.description).fetchOne(db)?.participantId
        }
        navigationController?.pushViewController(ExpenseDetailViewController(expenseId: expenseId, myParticipantId: me), animated: true)
    }

    private func scrollToBottomIfPinned() {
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

private struct MemberNotInLedger: LocalizedError {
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

private final class ChatCollectionView: UICollectionView {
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
