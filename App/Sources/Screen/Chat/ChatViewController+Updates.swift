import AgentClient
import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

extension ChatViewController {
    func bindSession() {
        session.onStreamingStateChange = { [weak self] in
            guard let self else { return }
            composer.isStreaming = session.isStreaming
            usage.streamingChanged(session)
            setNeedsUpdateProperties()
            refreshStatus()
            refreshPhotoMessages()
            endRetriesIfSettled()
        }
        bindPhotoUploads()
        session.onConversationChange = { [weak self] in
            self?.observation = nil
            self?.observe()
            if let self { usage.load(session) }
        }
        session.onRunError = { [weak self] message in
            let alert = UIAlertController(title: String(localized: "Couldn't save"), message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            self?.present(alert, animated: true)
        }
    }

    func observe() {
        let store = session.store
        if let ledger = session.scope.ledger {
            // The name too: the assistant can rename the ledger from this chat.
            ledgerObservation = ValueObservation.tracking { db in
                (try LedgerStore.isLedgerReadOnly(db, ledgerId: ledger.id), try String.fetchOne(db, sql: "SELECT name FROM ledger WHERE id = ?", arguments: [ledger.id.description]))
            }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] _, name in
                guard let self else { return }
                if let name { title = name }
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

    func apply(_ list: [Message]) {
        let previous = messages
        let offset = collectionView.preservedOffset?.y ?? collectionView.contentOffset.y
        let settling = list.filter { previous[$0.id]?.proposalState == .pending && $0.proposalState != .pending }.compactMap { message in
            dataSource.indexPath(for: Item(id: message.id)).flatMap { collectionView.layoutAttributesForItem(at: $0)?.frame }.map { (Item(id: message.id), $0) }
        }
        retainVisibleBottom()
        messages = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        if !pinnedToBottom, previous.values.first?.conversationId == list.first?.conversationId {
            unseenCount += list.count(where: { previous[$0.id] == nil && $0.role == .assistant && !Self.unannouncedKinds.contains($0.kind) })
        }
        // Swap each draft for its stored card in one snapshot so the list never shows both or neither.
        let waiting = Set(list.filter { NearbyCard.waitsForReply($0, streaming: session.isStreaming) }.map(\.id))
        let handOffs = handOffs(list, previous: previous, waiting: waiting)
        waitingCards = waiting
        hiddenCards = ChoiceCard.hiddenNearby(list)
        let drafts = handOffs.map { detachDraft(at: $0.draft.id == session.draftCard?.id ? Self.statusItem : Item(id: $0.draft.id)) }
        for (draft, card) in handOffs {
            adoptDraftRoute(draft.id, by: card)
            session.handOffDraft(draft.id)
        }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.main])
        if session.conversation.referenceConversationId != nil { snapshot.appendItems([Self.referenceItem]) }
        snapshot.appendItems(list.flatMap(items))
        let status = session.status
        if status != nil { snapshot.appendItems([Self.statusItem]) }
        if status != shownStatus, shownStatus != nil, status != nil {
            if Self.statusCard(status) == Self.statusCard(shownStatus) { snapshot.reconfigureItems([Self.statusItem]) } else { snapshot.reloadItems([Self.statusItem]) }
        }
        shownStatus = status
        syncQueued(Self.statusCard(status) == nil ? [] : session.queuedDrafts, in: &snapshot)
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        var reload: [Item] = []
        var reconfigure: [Item] = []
        let usageChanged = usage.refresh(messages, streaming: session.isStreaming)
        for message in list {
            guard previous[message.id] != message || usageChanged.contains(message.id) else { continue }
            let shown = items(message).filter(existing.contains)
            if previous[message.id].map(cellKind) != cellKind(message) { reload += shown } else { reconfigure += shown }
        }
        // The latest user message draws its consent state (sending, or the red !) from the reply after it.
        if let user = list.last(where: { $0.role == .user }), list.last.map({ previous[$0.id] != $0 }) == true || previous.count != list.count {
            reconfigure += items(user).filter { existing.contains($0) && !reload.contains($0) && !reconfigure.contains($0) }
        }
        snapshot.reloadItems(reload)
        snapshot.reconfigureItems(reconfigure)
        let animated = handOffs.isEmpty && view.window != nil && pendingSend == nil && cancelSendAnimation == nil
        let card = list.last { message in
            guard message.role == .assistant, message.kind != .text else { return false }
            let item = Item(id: message.id)
            return (!existing.contains(item) || previous[message.id]?.kind != message.kind)
                && snapshot.indexOfItem(item) != nil
        }
        let followsReply = card != nil || list.contains { previous[$0.id]?.text != $0.text }
        let follow = followsReply && view.window != nil && !previous.isEmpty && settling.isEmpty
        let update = { [self] in
            dataSource.apply(snapshot, animatingDifferences: animated) { [weak self] in
                if followsReply && !follow { self?.scrollToBottomIfPinned() }
                self?.finishSendAnimation()
                self?.updateJumpButton()
            }
        }
        if animated, !settling.isEmpty {
            settle(settling, from: offset, update: update)
        } else {
            update()
            if follow { followReply(card: card.map { Item(id: $0.id) }) }
        }
        reveal(Array(zip(handOffs.map(\.card), drafts)))
        askConsentForNewFailure(list, previous: previous)
    }

    // Each stored card wipes in over the draft it took over.
    private func reveal(_ cards: [(Message, UIView?)]) {
        guard !cards.isEmpty else { return }
        collectionView.layoutIfNeeded()
        for (card, draft) in cards {
            guard let path = dataSource.indexPath(for: Item(id: card.id)) else { continue }
            collectionView.cellForItem(at: path)?.firstSubview(of: ChatCardView.self)?.shine(revealing: draft)
        }
    }

    // The drafts the stored cards in this update take over. The cards a script creates arrive in the order it drew them; the first
    // draft without its card yet holds back the ones after it.
    private func handOffs(_ list: [Message], previous: [EntityID: Message], waiting: Set<EntityID>) -> [(draft: Message, card: Message)] {
        var handOffs: [(draft: Message, card: Message)] = []
        for draft in [session.draftCard].compactMap(\.self) + session.queuedDrafts {
            guard let card = list.first(where: { card in
                card.kind == draft.kind && !waiting.contains(card.id) && !handOffs.contains { $0.card.id == card.id }
                    && (previous[card.id]?.kind != draft.kind || waitingCards.contains(card.id))
            }) else { break }
            handOffs.append((draft, card))
        }
        return handOffs
    }

    // The draft and stored layouts don't line up, so the stored card wipes over the draft rather than morphing from it. The draft's own
    // view moves under the wipe instead of a snapshot, so its border keeps running and its loaded map stays until the band passes.
    func detachDraft(at item: Item) -> UIView? {
        guard let path = dataSource.indexPath(for: item),
              let cell = collectionView.cellForItem(at: path) as? UICollectionViewListCell,
              let card = cell.firstSubview(of: ChatCardView.self), let draft = card.superview else { return nil }
        let origin = card.frame.origin
        cell.contentConfiguration = nil
        draft.removeFromSuperview()
        draft.frame.origin = CGPoint(x: -origin.x, y: -origin.y)
        draft.isUserInteractionEnabled = false
        return draft
    }

    // Height, scroll position and the content swap of a confirmed or dismissed card share one spring; the list update
    // inherits the enclosing animation's timing, so the card and the viewport move on the same curve.
    func settle(_ cards: [(Item, CGRect)], from offset: CGFloat, update: () -> Void) {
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
    func followBottomEdge(of cards: [(Item, CGRect)], from offset: CGFloat) {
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

    func refreshUsage() {
        var snapshot = dataSource.snapshot()
        let changed = usage.refresh(messages, streaming: session.isStreaming).compactMap { messages[$0] }
            .flatMap(items).filter { snapshot.indexOfItem($0) != nil }
        guard !changed.isEmpty else { return }
        retainVisibleBottom()
        snapshot.reconfigureItems(changed)
        // Usage is metadata, not new reply content. Keep the reading position when it arrives.
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func refreshStatus() {
        guard !startingSend, pendingSend == nil else { return }
        let status = session.status
        let queued = Self.statusCard(status) == nil ? [] : session.queuedDrafts
        // A draft's route map goes with its draft; one handed off moved to its stored card.
        for id in planRoutes.keys where id.rawValue <= Message.draftId.rawValue && !session.drafts.values.contains(where: { $0.id == id }) {
            planRoutes[id] = nil
        }
        if status == nil { statusExpanded = false }
        var snapshot = dataSource.snapshot()
        guard status != shownStatus || queued != shownQueued, snapshot.numberOfSections > 0 else { return }
        retainVisibleBottom()
        let queuedChanged = queued != shownQueued
        syncQueued(queued, in: &snapshot)
        guard status != shownStatus else {
            dataSource.apply(snapshot, animatingDifferences: view.window != nil)
            return UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]) {
                self.scrollToBottomIfPinned()
            }
        }
        switch (shownStatus, status) {
        case (nil, .some):
            // The first card leads the ones a script drew with it.
            if let first = queued.first { snapshot.insertItems([Self.statusItem], beforeItem: Item(id: first.id)) } else { snapshot.appendItems([Self.statusItem]) }
        case (.some, nil):
            // UIKit clamps the offset immediately when the status row disappears. Reserve
            // its height before deletion so an in-flight bounds animation never jumps back.
            if collectionView.preservedOffset != nil, let path = dataSource.indexPath(for: Self.statusItem),
               let frame = collectionView.layoutAttributesForItem(at: path)?.frame {
                collectionView.contentInset.bottom += max(0, frame.height - (bottomOffset - collectionView.contentOffset.y))
            }
            snapshot.deleteItems([Self.statusItem])
        default:
            if Self.statusCard(status) == Self.statusCard(shownStatus) { snapshot.reconfigureItems([Self.statusItem]) } else { snapshot.reloadItems([Self.statusItem]) }
        }
        let grows = (Self.statusCard(status) != nil && Self.statusCard(shownStatus) != nil || queuedChanged) && view.window != nil
        let opensCard = Self.statusCard(status) != nil && shownStatus != nil && Self.statusCard(shownStatus) == nil && view.window != nil
        let bubble = opensCard && !UIAccessibility.isReduceMotionEnabled
            ? dataSource.indexPath(for: Self.statusItem)
                .flatMap { collectionView.cellForItem(at: $0)?.firstSubview(of: TypingBubbleView.self) }
                .map { TypingBubbleView.capture($0, in: collectionView) }
            : nil
        shownStatus = status
        // When the bubble morphs into the card, the morph is the transition: the list's own reload animation would show the new card
        // around the growing bubble.
        dataSource.apply(snapshot, animatingDifferences: grows || (opensCard && bubble == nil))
        if status != nil, !grows, !opensCard { followReply() }
        if let bubble, let path = dataSource.indexPath(for: Self.statusItem), let cell = collectionView.cellForItem(at: path) {
            morphingStatus = true
            TypingBubbleView.morph(from: bubble, into: cell, in: collectionView) { self.scrollToBottomIfPinned() } done: { self.morphingStatus = false }
        } else if grows || opensCard {
            // The card grows over the list's update animation; scrolling in its completion would jump the history up at once.
            UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]) {
                self.scrollToBottomIfPinned()
            }
        }
    }

    // The drafts after the first sit right under the status row, in their order: new ones are added after the last, one that
    // went away leaves, and one with a new frame redraws in place.
    func syncQueued(_ queued: [Message], in snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>) {
        snapshot.deleteItems(shownQueued.map { Item(id: $0.id) }.filter { item in snapshot.indexOfItem(item) != nil && !queued.contains { $0.id == item.id } })
        var anchor = Self.statusItem
        for draft in queued {
            let item = Item(id: draft.id)
            if snapshot.indexOfItem(item) == nil {
                if snapshot.indexOfItem(anchor) != nil { snapshot.insertItems([item], afterItem: anchor) } else { snapshot.appendItems([item]) }
            }
            if shownQueued.contains(where: { $0.id == draft.id && $0 != draft }) { snapshot.reconfigureItems([item]) }
            anchor = item
        }
        shownQueued = queued
    }

    // A script's steps fold under its status line; the reader opens them, and they stay open for the rest of the reply.
    func toggleStatusSteps() {
        statusExpanded.toggle()
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(Self.statusItem) != nil else { return }
        retainVisibleBottom()
        snapshot.reconfigureItems([Self.statusItem])
        dataSource.apply(snapshot, animatingDifferences: true)
        UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]) {
            self.scrollToBottomIfPinned()
        }
    }

    static func statusCard(_ status: AgentStatus?) -> String? {
        guard case .drafting = status else { return nil }
        return "draft"
    }
}
