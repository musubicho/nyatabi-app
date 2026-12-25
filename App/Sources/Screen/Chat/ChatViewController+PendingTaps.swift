import LedgerDomain
import LedgerPersistence
import UIKit

// Taps whose action may wait on the AI consent check. The UI shows them in progress from the tap; once the action starts, its own state
// (a running reply, uploading photos, an answered card) takes over, and a declined check puts the card back.
@MainActor final class ChatPendingTaps {
    var retries: Set<EntityID> = []
    var continuing: EntityID?
    var photos: Set<EntityID> = []
    var choices: [EntityID: ChoiceAnswer] = [:]
    var held: Set<EntityID> = []
}

extension ChatViewController {
    func retryFailure(_ message: Message) {
        if AISource.needsSignIn { return presentSignIn { [weak self] in self?.retryLatestFailure() } }
        guard pendingTaps.retries.insert(message.id).inserted else { return }
        refreshPlaceRow(for: message.id)
        withAIConsent { [weak self] in
            guard let self else { return }
            if message.error == "executionExpired" {
                endRetry(message.id)
                return sendAgain()
            }
            do {
                try session.retry(message)
            } catch {
                endRetry(message.id)
                let alert = UIAlertController(title: String(localized: "Couldn't retry"), message: NetworkFailure.message(error), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                return present(alert, animated: true)
            }
            // Nothing started (the reply had already finished): show the card as it now is. A started reply ends the spinner when it settles.
            if !session.isStreaming { endRetry(message.id) }
        } declined: { [weak self] in
            self?.endRetry(message.id)
        }
    }

    func endRetry(_ messageId: EntityID) {
        guard pendingTaps.retries.remove(messageId) != nil else { return }
        refreshPlaceRow(for: messageId)
    }

    func endRetriesIfSettled() {
        guard !session.isStreaming else { return }
        for id in pendingTaps.retries { endRetry(id) }
    }

    func continueReply(_ message: Message) {
        guard !session.isContinuing, pendingTaps.continuing == nil else { return }
        pendingTaps.continuing = message.id
        reconfigure(kind: .executionLocation)
        withAIConsent { [weak self] in
            guard let self else { return }
            do {
                try session.retry(message)
                pendingTaps.continuing = nil
            } catch {
                endContinue()
                Self.showContinueFailure(NetworkFailure.message(error))
            }
        } declined: { [weak self] in
            self?.endContinue()
        }
    }

    private func endContinue() {
        pendingTaps.continuing = nil
        reconfigure(kind: .executionLocation)
    }

    // A message sent before consent was known: it is already in the chat; its turn starts once the check allows AI, and a declined
    // check leaves it unsent with a red ! (Try Again / Delete).
    func confirmHeld(_ messageId: EntityID) {
        guard pendingTaps.held.insert(messageId).inserted else { return }
        refreshPlaceRow(for: messageId)
        withAIConsent({ [weak self] in
            guard let self else { return }
            pendingTaps.held.remove(messageId)
            do {
                try session.sendHeld(messageId: messageId)
            } catch {
                let alert = UIAlertController(title: String(localized: "Couldn't send"), message: NetworkFailure.message(error), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                present(alert, animated: true)
            }
            endHeld(messageId)
        }, declined: { [weak self] in
            guard let self else { return }
            pendingTaps.held.remove(messageId)
            session.declineHeld(messageId: messageId)
            endHeld(messageId)
        }, reportsErrors: false)
    }

    private func endHeld(_ messageId: EntityID) {
        images[messageId] = bubblePhotos(messageId)
        refreshPlaceRow(for: messageId)
    }

    // The latest message, from the user, with no turn: sent before consent was allowed and then declined (or the app quit meanwhile).
    func unsentActions(_ message: Message) -> UnsentActions? {
        guard session.fakeReply == nil, !session.isStreaming, !isReadOnlyLedger, !pendingTaps.held.contains(message.id),
              let latest = messages.values.max(by: { ($0.createdAt, $0.id.rawValue) < ($1.createdAt, $1.id.rawValue) }), latest.id == message.id,
              photoUploads.states[message.id]?.allSatisfy({ $0.state == .uploaded }) ?? true,
              !session.hasTurn(messageId: message.id) else { return nil }
        return UnsentActions(onRetry: { [weak self] in self?.confirmHeld(message.id) },
                             onDelete: { [weak self] in self?.confirmDeleteUnsent(message.id) })
    }

    // A failed photo reads as uploading again from the tap; the store's own pending state replaces it once the upload restarts.
    func photoTap(_ messageId: EntityID, _ work: @escaping (ChatSession) throws -> Void) {
        guard pendingTaps.photos.insert(messageId).inserted else { return }
        refreshPlaceRow(for: messageId)
        withAIConsent { [weak self] in
            self?.pendingTaps.photos.remove(messageId)
            self?.photoAction(work)
            self?.refreshPlaceRow(for: messageId)
        } declined: { [weak self] in
            self?.pendingTaps.photos.remove(messageId)
            self?.refreshPlaceRow(for: messageId)
        }
    }
}
