import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

final class GroupChatViewController: UIViewController, UICollectionViewDelegate {
    let ledger: Ledger
    let composer = ChatComposerView()
    var collectionView: UICollectionView!
    private(set) var dataSource: UICollectionViewDiffableDataSource<Int, GroupItem>!
    private(set) var rows: [EntityID: GroupRow] = [:]
    private var messageOrder: [EntityID] = []
    private(set) var timeline: GroupTimeline?
    private(set) var people = GroupPeople()
    private(set) var me: GroupIdentity?
    private var focus: EntityID?
    private var limit = 200
    private var observing: Task<Void, Never>?
    private var membership: AnyDatabaseCancellable?
    private var loadingEarlier = false
    private var didPosition = false
    private(set) var isReadOnly = false
    private(set) var isEnded = false
    var replyTo: EntityID? { didSet { updateComposerMode() } }
    var editingId: EntityID? { didSet { updateComposerMode() } }
    var chosenMentions: [String: String] = [:]
    let mentionStrip = UIStackView()
    private var replySwipe: GroupReplySwipe?
    let liveBanner = GroupLiveBanner()
    var liveRows: [GroupMessage] = []
    var liveObserving: Task<Void, Never>?
    var liveRefresh: Task<Void, Never>?
    var liveConnection: Task<Void, Never>?
    var suggestions: [GroupSuggestion] = []
    var agentTyping: [String] = []
    var asking: Set<EntityID> = []
    var agentNotice: GroupAgentNotice? { didSet { updateComposerMode() } }
    var agentObserving: [Task<Void, Never>] = []
    let cards = GroupCardModel()
    var heldRender: (changed: Set<GroupItem>, timelineChanged: Bool) = ([], false)
    private var shownRows: [EntityID: GroupRow] = [:]
    var renderHolds: Set<RenderHold> = []
    var menuHold = 0
    var menuPreview: (source: UIView, snapshot: UIView)?
    var pendingSends: [GroupPendingSend] = []
    var landing: [EntityID: ChatSendOrigin] = [:]
    var flights: [EntityID: () -> Void] = [:]

    init(ledger: Ledger, focus: EntityID? = nil) {
        self.ledger = ledger
        self.focus = focus
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        observing?.cancel()
        liveObserving?.cancel()
        liveRefresh?.cancel()
        liveConnection?.cancel()
        agentObserving.forEach { $0.cancel() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = ledger.name
        view.backgroundColor = .pageBackground
        navigationItem.largeTitleDisplayMode = .never
        let settings = UIBarButtonItem(image: UIImage(systemName: "person.2.fill"), primaryAction: UIAction { [weak self] _ in self?.openSettings() })
        settings.accessibilityLabel = String(localized: "Group Settings")
        navigationItem.rightBarButtonItem = settings
        people = GroupPeople.load(ledgerId: ledger.id)
        cards.onChange = { [weak self] id in self?.render(reconfiguring: [.message(id)]) }
        configureList()
        configureLiveBanner()
        configureComposer()
        observeMembership()
        Task { [weak self] in
            guard let self else { return }
            me = await AppServices.group.me
            observe()
            observeLiveLocations()
            observeAgent()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        GroupNotices.visibleLedgerId = ledger.id
        startLiveBanner()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        GroupNotices.visibleLedgerId = ledger.id
        markReadIfAtBottom()
        retryCardResolutions()
        #if DEBUG
        if PromoScene.launched != nil { return }
        #endif
        Task { await PushNotifications.shared.refresh(requestPermission: true) }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if GroupNotices.visibleLedgerId == ledger.id { GroupNotices.visibleLedgerId = nil }
        abandonSends()
        restoreMenuSource()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stopLiveBanner()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateBottomInset()
        alignToBottom()
    }

    func alignToBottom() {
        let banner = liveBannerInset
        let visible = collectionView.bounds.height - collectionView.safeAreaInsets.top - collectionView.safeAreaInsets.bottom - collectionView.contentInset.bottom - banner
        let top = (banner + max(0, visible - collectionView.contentSize.height)).rounded()
        collectionView.verticalScrollIndicatorInsets.top = banner
        guard abs(collectionView.contentInset.top - top) > 0.5 else { return }
        collectionView.contentInset.top = top
    }

    func focus(on message: EntityID?) {
        guard let message else { return scrollToBottom(animated: true) }
        focus = message
        positionOnFocus(animated: true)
    }

    private func configureList() {
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.showsSeparators = false
        config.backgroundColor = .pageBackground
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: config))
        collectionView.keyboardDismissMode = .interactive
        collectionView.delegate = self
        collectionView.allowsSelection = false
        replySwipe = GroupReplySwipe(in: collectionView, host: self) { [weak self] in self?.replyAction(at: $0) }
        collectionView.accessibilityIdentifier = "group-chat-list"
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let message = UICollectionView.CellRegistration<UICollectionViewListCell, EntityID> { [weak self] cell, _, id in
            guard let self, let row = rows[id] else { return }
            cell.contentConfiguration = UIHostingConfiguration {
                GroupBubble(row: row, online: AppServices.group.isConnected,
                            onReact: { [weak self] emoji in self?.toggle(emoji, on: id) },
                            onPicture: { [weak self] index in self?.openPicture(index, in: id) },
                            onLocation: { [weak self] in self?.openLocation(id) },
                            onRetry: { [weak self] in self?.retry(id) },
                            onStorage: { [weak self] in self?.navigationController?.pushViewController(StorageViewController(), animated: true) })
            }
            .margins(.horizontal, Spacing.l)
            .margins(.vertical, 3)
            cell.backgroundConfiguration = .clear()
        }
        let card = cardRegistration()
        let suggestion = suggestionRegistration()
        let typing = typingRegistration()
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            switch item {
            case let .message(id) where self?.rows[id]?.card != nil:
                collectionView.dequeueConfiguredReusableCell(using: card, for: indexPath, item: id)
            case let .message(id):
                collectionView.dequeueConfiguredReusableCell(using: message, for: indexPath, item: id)
            case let .suggestion(id):
                collectionView.dequeueConfiguredReusableCell(using: suggestion, for: indexPath, item: id)
            case .typing:
                collectionView.dequeueConfiguredReusableCell(using: typing, for: indexPath, item: item)
            }
        }
    }

    private func observe() {
        guard let me else { return }
        observing?.cancel()
        let values = AppServices.groupStore.timeline(ledgerId: ledger.id, limit: limit, me: me)
        observing = Task { [weak self] in
            do {
                for try await timeline in values { self?.apply(timeline) }
            } catch {}
        }
    }

    private func observeMembership() {
        let ledgerId = ledger.id
        membership = ValueObservation.tracking { db in
            (try SyncLedger.fetchOne(db, key: ledgerId), try Ledger.fetchOne(db, key: ledgerId)?.archivedAt != nil)
        }
        .start(in: AppServices.store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] sync, ended in
            guard let self else { return }
            isEnded = ended
            let wasReadOnly = isReadOnly
            isReadOnly = ended || sync.map { $0.state != .active } ?? true
            updateComposerMode()
            if wasReadOnly != isReadOnly { render(reconfiguring: rows.values.filter { $0.card != nil }.map { .message($0.id) }) }
        }
    }

    private func apply(_ timeline: GroupTimeline) {
        guard let me else { return }
        let first = self.timeline == nil
        self.timeline = timeline
        var next: [EntityID: GroupRow] = [:]
        var order: [EntityID] = []
        let byId = Dictionary(timeline.messages.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let quoted: (EntityID?) -> GroupMessage? = { id in id.flatMap { byId[$0] ?? (try? AppServices.groupStore.message(id: $0)) ?? nil } }
        var previous: GroupRow?
        let messageRows = timeline.messages.map { message in
            var row = GroupRow(message: message, people: people, me: me, quoted: quoted(message.replyTo))
            row.showsSender = previous.map { $0.recalled || $0.mine || $0.sender != row.sender } ?? true
            previous = row
            return row
        }
        for row in GroupRow.invocationRuns(messageRows) {
            next[row.id] = row
            order.append(row.id)
        }
        for draft in timeline.drafts {
            let row = GroupRow(draft: draft, people: people, me: me, directory: AppServices.groupDrafts, quoted: quoted(draft.replyTo))
            next[row.id] = row
            order.append(row.id)
        }
        claimLandings(order.compactMap { next[$0] }.filter { rows[$0.id] == nil })
        rows = next
        messageOrder = order
        render(timelineChanged: true)
        if first { retryCardResolutions() }
    }

    func render(reconfiguring changes: [GroupItem] = [], timelineChanged changedTimeline: Bool = false) {
        guard timeline != nil else { return }
        heldRender = (heldRender.changed.union(changes), heldRender.timelineChanged || changedTimeline)
        if !renderHolds.isEmpty, landing.isEmpty { return }
        let stale = messageOrder.filter { id in shownRows[id].map { $0 != rows[id] } ?? false }.map(GroupItem.message)
        let changed = Array(heldRender.changed.union(stale)), timelineChanged = heldRender.timelineChanged
        heldRender = ([], false)
        shownRows = rows
        let wasAtBottom = !didPosition || isNearBottom
        let previousFirst = dataSource.snapshot().itemIdentifiers.first
        let previousHeight = collectionView.contentSize.height
        let order = GroupItem.layout(messages: messageOrder, suggestions: suggestions, typing: !agentTyping.isEmpty, now: Date())
        var snapshot = NSDiffableDataSourceSnapshot<Int, GroupItem>()
        snapshot.appendSections([0])
        snapshot.appendItems(order)
        snapshot.reconfigureItems(changed.filter(Set(order).contains))
        let prepended = previousFirst.map { order.first != $0 && order.contains($0) } ?? false
        let reconfigureOnly = order == dataSource.snapshot().itemIdentifiers
        if didPosition, view.window != nil {
            if !landing.isEmpty { return land(snapshot, timelineChanged: timelineChanged) }
            if reconfigureOnly, !snapshot.reconfiguredItemIdentifiers.isEmpty {
                return resize(snapshot, anchoredToBottom: wasAtBottom, timelineChanged: timelineChanged)
            }
        }
        dataSource.apply(snapshot, animatingDifferences: didPosition && !prepended) { [weak self] in
            guard let self else { return }
            if prepended {
                collectionView.layoutIfNeeded()
                collectionView.contentOffset.y += collectionView.contentSize.height - previousHeight
            } else if !didPosition {
                didPosition = true
                if focus != nil { positionOnFocus(animated: false) } else { scrollToBottom(animated: false) }
            } else if wasAtBottom {
                scrollToBottom(animated: true)
            }
            finishRender(timelineChanged: timelineChanged)
        }
    }

    func finishRender(timelineChanged: Bool) {
        alignToBottom()
        markReadIfAtBottom()
        guard timelineChanged else { return }
        loadingEarlier = false
        loadEarlierIfAtTop()
    }

    private func positionOnFocus(animated: Bool) {
        guard let focus, let indexPath = dataSource.indexPath(for: .message(focus)) else { return scrollToBottom(animated: animated) }
        self.focus = nil
        collectionView.layoutIfNeeded()
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: animated)
    }

    func scrollToBottom(animated: Bool) {
        guard collectionView.numberOfSections > 0 else { return }
        let count = collectionView.numberOfItems(inSection: 0)
        guard count > 0 else { return }
        collectionView.layoutIfNeeded()
        collectionView.scrollToItem(at: IndexPath(item: count - 1, section: 0), at: .bottom, animated: animated)
    }

    private var isNearBottom: Bool {
        let inset = collectionView.adjustedContentInset
        let bottom = collectionView.contentSize.height - collectionView.bounds.height + inset.bottom
        return collectionView.contentOffset.y >= bottom - 80
    }

    private func updateBottomInset() {
        guard composer.window != nil else { return }
        let top = composer.convert(composer.bounds, to: view).minY
        let strip = mentionStrip.isHidden ? 0 : mentionStrip.bounds.height + Spacing.s
        let bottom = max(0, view.bounds.maxY - top - view.safeAreaInsets.bottom) + strip + Spacing.s
        guard collectionView.contentInset.bottom != bottom else { return }
        let pinned = isNearBottom
        cancelFlights()
        collectionView.contentInset.bottom = bottom
        collectionView.verticalScrollIndicatorInsets.bottom = bottom
        if pinned { scrollToBottom(animated: false) }
    }

    private func markReadIfAtBottom() {
        guard view.window != nil, isNearBottom, let last = timeline?.messages.last, (timeline?.unread ?? 0) > 0 || last.ordinal > (timeline?.state.readOrdinal ?? 0) else { return }
        let ledgerId = ledger.id
        Task { await AppServices.group.markRead(ledgerId: ledgerId, ordinal: last.ordinal) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { loadEarlierIfAtTop() }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { cancelFlights() }

    private func loadEarlierIfAtTop() {
        guard didPosition, !loadingEarlier, collectionView.contentOffset.y < 240, let timeline else { return }
        if timeline.messages.count >= limit {
            loadingEarlier = true
            limit += 200
            observe()
        } else if !timeline.state.historyComplete, AppServices.group.isConnected {
            loadingEarlier = true
            let ledgerId = ledger.id
            Task { [weak self] in
                try? await AppServices.group.loadEarlier(ledgerId: ledgerId)
                try? await Task.sleep(for: .seconds(1))
                self?.loadingEarlier = false
            }
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { markReadIfAtBottom() }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { markReadIfAtBottom() }
    }

    private func openSettings() {
        let settings = UIHostingController(rootView: GroupSettingsView(ledger: ledger, people: people))
        settings.title = String(localized: "Group Settings")
        navigationController?.pushViewController(settings, animated: true)
    }

    private func openPicture(_ index: Int, in id: EntityID) {
        guard let me, let timeline else { return }
        let entries = GroupMedia.entries(messages: timeline.messages, drafts: timeline.drafts, people: people, me: me, trip: ledger.name,
                                         directory: AppServices.groupDrafts)
        guard let position = GroupMedia.position(of: id, picture: index, in: entries) else { return }
        let viewer = MediaViewerController(items: entries.map(\.item), index: position)
        viewer.sourceView = { item in MediaAnchors.view(for: item.id) }
        viewer.menu = { [weak self, weak viewer] item, image in
            guard let self, let viewer, let entry = entries.first(where: { $0.item.id == item.id }) else { return [] }
            return pictureMenu(entry, image: image, viewer: viewer)
        }
        viewer.present(from: self)
    }

    private func pictureMenu(_ entry: GroupMedia.Entry, image: UIImage?, viewer: MediaViewerController) -> [UIMenuElement] {
        var actions = MediaViewerController.standardActions(image: image, sourceView: viewer.more)
        actions.append(UIAction(title: String(localized: "Show in Chat"), musubi: "bubble.left.and.bubble.right") { [weak self, weak viewer] _ in
            viewer?.closeViewer { self?.focus(on: entry.messageId) }
        })
        if entry.mine, let image = entry.image {
            let delete = UIAction(title: String(localized: "Delete Photo"), musubi: "trash", attributes: .destructive) { [weak self, weak viewer] _ in
                guard let viewer else { return }
                self?.confirmDelete(image, from: viewer)
            }
            actions.append(UIMenu(options: .displayInline, children: [delete]))
        }
        return actions
    }

    private func confirmDelete(_ image: GroupImage, from viewer: MediaViewerController) {
        let ledgerId = ledger.id
        let alert = UIAlertController(title: String(localized: "Delete this photo?"),
                                      message: String(localized: "It's removed for everyone on this trip and frees your cloud storage."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { [weak viewer] _ in
            Task {
                do {
                    try await AppServices.relay.deleteGroupImages([(ledgerId: ledgerId, sha256: image.sha256)])
                    viewer?.closeViewer()
                } catch {
                    Toast.show(String(localized: "Couldn't delete"), detail: NetworkFailure.message(error), style: .failure)
                }
            }
        })
        viewer.present(alert, animated: true)
    }

    func toggle(_ emoji: String, on id: EntityID) {
        guard let me = people.me, let message = timeline?.messages.first(where: { $0.id == id }) else { return }
        let on = !(message.reactions[emoji]?.contains(me) ?? false)
        let ledgerId = ledger.id
        Task {
            do {
                try await AppServices.group.react(ledgerId: ledgerId, id: id, emoji: emoji, on: on, participantId: me)
            } catch {
                Toast.show(String(localized: "Couldn't react"), detail: NetworkFailure.message(error), style: .failure)
            }
        }
    }

    func retry(_ id: EntityID) {
        Task { try? await AppServices.group.retry(id) }
    }
}
