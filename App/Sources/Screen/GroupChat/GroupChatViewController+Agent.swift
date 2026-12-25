import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

extension GroupChatViewController {
    func observeAgent() {
        if let stage {
            suggestions = stage.suggestions
            agentTyping = stage.typing
            asking = stage.asking
            return render()
        }
        let ledgerId = ledger.id
        let group = AppServices.group
        agentObserving.forEach { $0.cancel() }
        agentObserving = [
            Task { [weak self] in
                for await list in group.suggestions(ledgerId: ledgerId) {
                    guard let self else { return }
                    suggestions = list
                    asking.formIntersection(list.map(\.id))
                    render()
                }
            },
            Task { [weak self] in
                for await invokers in group.agentTyping(ledgerId: ledgerId) {
                    guard let self else { return }
                    agentTyping = invokers
                    render()
                }
            },
            Task { [weak self] in
                for await error in group.agentErrors(ledgerId: ledgerId) {
                    self?.show(GroupAgentFeedback(error.code), trigger: error.triggerId)
                }
            },
            Task { [weak self] in
                for await connected in group.connectionChanges() where connected {
                    self?.retryCardResolutions()
                }
            },
        ]
    }

    func show(_ feedback: GroupAgentFeedback, trigger: EntityID? = nil) {
        if let toast = feedback.toast {
            if feedback.retryable, let trigger, canRetryAgent(trigger) {
                Toast.show(toast, detail: feedback.detail, style: .failure, action: String(localized: "Try Again"), icon: "arrow.clockwise") { [weak self] in
                    self?.retryAgent(trigger)
                }
            } else {
                Toast.show(toast, detail: feedback.detail, style: .failure)
            }
        }
        if let notice = feedback.notice { agentNotice = notice }
    }

    // Only the author of a mention can run it again; a suggestion or poll turn is asked for again from its own card.
    private func canRetryAgent(_ triggerId: EntityID) -> Bool {
        guard let me, let message = timeline?.messages.first(where: { $0.id == triggerId }) else { return false }
        return me.userId != nil && message.isMine(me) && message.deletedAt == nil && message.mentions.contains(GroupMessage.agentParticipantId)
    }

    // Musubi reads as typing from the tap; the server's typing frames replace this once the turn starts.
    func retryAgent(_ triggerId: EntityID) {
        guard let participant = people.me, !agentTyping.contains(participant) else { return }
        agentTyping.append(participant)
        render()
        let ledgerId = ledger.id
        Task { [weak self] in
            do {
                try await AppServices.group.retryAgent(ledgerId: ledgerId, triggerId: triggerId)
            } catch is GroupAgentError {
                self?.endRetryTyping(participant)
            } catch {
                self?.endRetryTyping(participant)
                Toast.show(String(localized: "Couldn't ask Musubi"), detail: NetworkFailure.message(error), style: .failure)
            }
        }
    }

    private func endRetryTyping(_ participant: String) {
        agentTyping.removeAll { $0 == participant }
        render()
    }

    func ask(_ suggestionId: EntityID) {
        guard !asking.contains(suggestionId) else { return }
        asking.insert(suggestionId)
        agentNotice = nil
        render(reconfiguring: [.suggestion(suggestionId)])
        let ledgerId = ledger.id
        Task { [weak self] in
            do {
                try await AppServices.group.ask(ledgerId: ledgerId, suggestionId: suggestionId)
            } catch is GroupAgentError {
                // GroupSync also emits it on agentErrors, which show(_:) already handles.
            } catch {
                Toast.show(String(localized: "Couldn't ask Musubi"), detail: NetworkFailure.message(error), style: .failure)
            }
            guard let self else { return }
            asking.remove(suggestionId)
            render(reconfiguring: [.suggestion(suggestionId)])
        }
    }

    func ignore(_ suggestionId: EntityID) {
        let ledgerId = ledger.id
        Task { await AppServices.group.dismiss(ledgerId: ledgerId, suggestionId: suggestionId) }
    }

    func openAgentNotice(_ notice: GroupAgentNotice) {
        agentNotice = nil
        switch notice {
        case .quota:
            present(PaywallViewController(context: AIQuotaNotice.paywall(refillsAt: AIQuotaNotice.refillsAt)), animated: true)
        case .signIn:
            presentSignIn(style: .full)
        case .cloud:
            navigationController?.pushViewController(AgentSettingsViewController(), animated: true)
        }
    }

    func suggestionRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, EntityID> {
        UICollectionView.CellRegistration { [weak self] cell, _, id in
            guard let self, let suggestion = suggestions.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = GroupSuggestionConfiguration(intent: suggestion.intent, asking: asking.contains(id),
                                                                     onIgnore: { [weak self] in self?.ignore(id) },
                                                                     onAsk: { [weak self] in self?.ask(id) })
            cell.backgroundConfiguration = .clear()
        }
    }

    func typingRegistration() -> UICollectionView.CellRegistration<UICollectionViewListCell, GroupItem> {
        UICollectionView.CellRegistration { cell, _, _ in
            cell.contentConfiguration = GroupAgentTypingConfiguration()
            cell.backgroundConfiguration = .clear()
        }
    }
}

extension GroupAgentNotice {
    @MainActor var text: String {
        switch self {
        case .quota: AIQuotaNotice.text(refillsAt: AIQuotaNotice.refillsAt)
        case .signIn: AISource.signInNotice
        case .cloud: String(localized: "Musubi in group chats needs Cloud AI")
        }
    }

    var action: String? {
        switch self {
        case .quota: nil
        case .signIn: String(localized: "Sign In")
        case .cloud: String(localized: "Settings")
        }
    }
}
