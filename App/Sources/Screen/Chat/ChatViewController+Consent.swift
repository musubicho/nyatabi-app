import LedgerDomain
import LedgerPersistence
import UIKit

// AI consent never shows as a failed reply. Entering the chat asks the server whether consent still stands and shows the sheet when
// it does not; a reply the server refuses for consent hides its failure card, keeps the user's message in its sending state while the
// sheet is up, and is retried once consent is allowed. Declining leaves the red ! on the message (Try Again asks again).
extension ChatViewController {
    static func isConsentFailure(_ message: Message) -> Bool {
        message.role == .assistant && message.status == .failed && AgentFailure.needsConsent(message.error)
    }

    // A failed reply with text already streamed keeps its card: the text belongs to the conversation.
    static func hidesConsentFailure(_ message: Message) -> Bool {
        isConsentFailure(message) && message.segments.isEmpty
    }

    func waitsOnConsent(_ failed: Message) -> Bool {
        pendingTaps.consent.contains(failed.id) || pendingTaps.retries.contains(failed.id)
    }

    // The hidden consent failure that answered this user message, when it is the latest reply.
    func consentFailure(answering user: Message) -> Message? {
        guard user.role == .user, session.fakeReply == nil else { return nil }
        let ordered = messages.values.sorted { ($0.createdAt, $0.id.rawValue) < ($1.createdAt, $1.id.rawValue) }
        guard let last = ordered.last, Self.hidesConsentFailure(last),
              ordered.last(where: { $0.role == .user })?.id == user.id else { return nil }
        return last
    }

    func checkConsentOnArrival() {
        guard !pendingTaps.consentChecked, session.fakeReply == nil, AISource.isCloud, !AISource.needsSignIn else { return }
        pendingTaps.consentChecked = true
        Task { [weak self] in
            guard let shown = try? await AIPrivacy.shared.disclosure(refresh: true), !shown.granted,
                  let self, view.window != nil else { return }
            _ = try? await AIPrivacy.shared.authorize(from: self)
        }
    }

    // A consent failure that just arrived asks once on its own; an older one waits for Try Again.
    func askConsentForNewFailure(_ list: [Message], previous: [EntityID: Message]) {
        guard !previous.isEmpty, session.fakeReply == nil, let failed = list.last, Self.hidesConsentFailure(failed),
              previous[failed.id].map(Self.hidesConsentFailure) != true,
              pendingTaps.consentAsked.insert(failed.id).inserted else { return }
        askConsent(retrying: failed)
    }

    func askConsent(retrying failed: Message) {
        guard pendingTaps.consent.insert(failed.id).inserted else { return }
        refreshConsentRow(failed)
        withAIConsent({ [weak self] in
            guard let self else { return }
            // From the sheet to the retried reply the message stays in its sending state; endRetriesIfSettled ends it.
            pendingTaps.consent.remove(failed.id)
            pendingTaps.retries.insert(failed.id)
            do {
                try session.retry(failed)
                if !session.isStreaming { pendingTaps.retries.remove(failed.id) }
            } catch {
                pendingTaps.retries.remove(failed.id)
                let alert = UIAlertController(title: String(localized: "Couldn't send"), message: NetworkFailure.message(error), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                present(alert, animated: true)
            }
            refreshConsentRow(failed)
        }, declined: { [weak self] in
            self?.pendingTaps.consent.remove(failed.id)
            self?.refreshConsentRow(failed)
        }, reportsErrors: false)
    }

    func refreshConsentRow(_ failed: Message) {
        let user = messages.values.filter { $0.role == .user && ($0.createdAt, $0.id.rawValue) < (failed.createdAt, failed.id.rawValue) }
            .max { ($0.createdAt, $0.id.rawValue) < ($1.createdAt, $1.id.rawValue) }
        if let user { refreshPlaceRow(for: user.id) }
    }
}
