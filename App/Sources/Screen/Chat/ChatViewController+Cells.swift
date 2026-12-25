import AgentClient
import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

extension ChatViewController {
    func userRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Message> {
        UICollectionView.CellRegistration<UICollectionViewListCell, Message> { [unowned self] cell, _, message in
            let photos = userImages(message.id)
            let uploads = photoUploadOverlays(message.id), failure = photoFailureActions(message)
            cell.contentConfiguration = UIHostingConfiguration {
                UserBubbleView(text: message.text, photos: photos, uploads: uploads, failure: failure, places: message.bubblePlaces, sources: message.sources,
                               isEditing: editingMessage?.id == message.id,
                               menuActions: { [weak self] in self?.turnActions(for: message.id) ?? [] },
                               onRetryPhotos: { [weak self] in self?.retryPhotos(message.id) },
                               photoAnchor: { ChatMedia.id(message.id, $0) },
                               onOpenPhoto: { [weak self] in self?.openPhoto($0, in: message.id) },
                               onOpenPlaces: { [weak self] in self?.openPlaces($0) })
            }.margins(.vertical, 2)
        }
    }

    func assistantRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, (Message, Int)> {
        UICollectionView.CellRegistration<UICollectionViewListCell, (Message, Int)> { [unowned self] cell, _, item in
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
    }

    func proposalConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            let target = session.targetLedger(for: message)
            let preview = (target.map { ProposalPreview.make(payload: message.payload, createdAt: message.createdAt, ledger: $0, store: session.store, expenseId: message.expenseId, drafting: message.proposalState == .drafting) }
                ?? .failure(ProposalError.ledgerUnavailable(.noTargetLedger)))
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
    }

    func ledgerProposalConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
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
    }

    func referenceRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Item> {
        UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, _ in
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
    }

    func statusRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Item> {
        UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, _ in
            let status = shownStatus ?? .thinking
            if case .thinking = status {
                cell.contentConfiguration = TypingBubbleConfiguration()
            } else {
                cell.contentConfiguration = UIHostingConfiguration { AgentStatusView(status: status) }.margins(.vertical, 2)
            }
        }
    }

    func repaymentConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            let participants = session.targetLedger(for: message).flatMap { try? session.store.participants(ledgerId: $0.id) } ?? []
            let resolved = Result { try RepaymentProposal.decode(message.payload ?? "").resolve(participants: participants.map { ($0.id, $0.name) }) }
            let names = Dictionary(uniqueKeysWithValues: participants.map { ($0.id, $0.name) })
            cell.contentConfiguration = RepaymentCardConfiguration(
                id: message.id, readOnly: isReadOnlyLedger, state: message.proposalState ?? .dismissed, repayment: resolved, names: names,
                accepting: acceptingProposal == message.id,
                onAccept: { [weak self] in self?.accept(message) },
                onDismiss: { [weak self] in self?.session.dismiss(message) })
        }
    }

    func failedRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Message> {
        UICollectionView.CellRegistration<UICollectionViewListCell, Message> { [unowned self] cell, _, message in
            cell.contentConfiguration = UIHostingConfiguration {
                FailedMessageView(segments: message.segments, error: message.error ?? String(localized: "Failed")) { [weak self] in
                    if AISource.needsSignIn { self?.presentSignIn { self?.retryLatestFailure() }; return }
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
    }

    func executionRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, Message> {
        UICollectionView.CellRegistration<UICollectionViewListCell, Message> { [unowned self] cell, _, message in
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
    }

    func openPlaces(_ places: [Candidate]) {
        composer.placesPicker.show(places)
    }

    func items(_ message: Message) -> [Item] {
        guard !waitingCards.contains(message.id), !hiddenCards.contains(message.id) else { return [] }
        guard message.role == .assistant, message.kind == .text, message.status != .failed else { return [Item(id: message.id)] }
        return message.segments.indices.map { Item(id: message.id, bubble: $0) }
    }

    func userImages(_ messageId: EntityID) -> [BubblePhoto] {
        if let cached = images[messageId] { return cached }
        let photos = bubblePhotos(messageId)
        images[messageId] = photos
        return photos
    }

    func bubblePhotos(_ messageId: EntityID) -> [BubblePhoto] {
        let stored = (try? session.store.messagePhotos(messageId: messageId)) ?? []
        photoUploads.states[messageId] = stored.map { ($0.id, $0.removed ? .uploaded : $0.upload) }
        return stored.map { photo in
            if photo.removed { return .removed }
            return photo.data.flatMap(UIImage.init(data:)).map(BubblePhoto.image) ?? .unavailable
        }
    }

    func openPhoto(_ index: Int, in messageId: EntityID) {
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

    func retryPhotos(_ messageId: EntityID) {
        images[messageId] = bubblePhotos(messageId)
        refreshPlaceRow(for: messageId)
    }

    func cellKind(_ message: Message) -> Int {
        if message.kind == .ledgerProposal { return 5 }
        if message.kind == .proposal { return 3 }
        if message.kind == .repayment { return 4 }
        if message.kind == .planProposal { return 6 }
        if message.kind == .planChanges { return 7 }
        if message.kind == .booking { return 11 }
        if message.kind == .nearbyResult { return 12 }
        if message.kind == .weatherNotice { return 13 }
        if message.kind == .choice { return 14 }
        if message.kind == .compaction { return 8 }
        if message.kind == .memoryWritten { return 9 }
        if message.kind == .memoryUsed { return 10 }
        return switch (message.role, message.status) {
        case (.user, _): 0
        case (.assistant, .failed): 1
        case (.assistant, _): 2
        }
    }
}
