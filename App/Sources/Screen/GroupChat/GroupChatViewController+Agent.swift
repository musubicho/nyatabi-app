import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

extension GroupChatViewController {
    func observeAgent() {
        if let stage {
            agentTyping = stage.typing
            return render()
        }
        let ledgerId = ledger.id
        let group = AppServices.group
        agentObserving.forEach { $0.cancel() }
        agentObserving = [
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
        if feedback.notice == .quota { suggestSharingPoints() }
    }

    // Out of points: when no member shares AI points with this group, the notice says one can.
    private func suggestSharingPoints() {
        guard let session = AISource.sessionToken else { return }
        let ledgerId = ledger.id
        Task { [weak self] in
            guard let pool = try? await AppServices.relay.aiPool(ledgerId: ledgerId, sessionToken: session), !pool.hasPointsLeft,
                  let self, agentNotice == .quota else { return }
            agentNotice = .quotaPool
        }
    }

    // Only the author of a mention can run it again; a poll turn is asked for again from its own card.
    private func canRetryAgent(_ triggerId: EntityID) -> Bool {
        guard let me, let message = timeline?.messages.first(where: { $0.id == triggerId }) else { return false }
        return me.userId != nil && message.isMine(me) && message.deletedAt == nil && message.mentions.contains(GroupMessage.agentParticipantId)
    }

    // Runs the mention again on this phone; its typing and any failure arrive through GroupSync like the first run's.
    func retryAgent(_ triggerId: EntityID) {
        guard let participant = people.me else { return }
        GroupAgentRunner.shared.retry(ledgerId: ledger.id, title: ledger.name, triggerId: triggerId, participantId: participant)
    }

    func openAgentNotice(_ notice: GroupAgentNotice) {
        agentNotice = nil
        switch notice {
        case .quota, .quotaPool:
            present(PaywallViewController(context: AIQuotaNotice.paywall(refillsAt: AIQuotaNotice.refillsAt)), animated: true)
        case .signIn:
            presentSignIn(style: .full)
        case .cloud:
            navigationController?.pushViewController(AgentSettingsViewController(), animated: true)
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
        case .quotaPool: AIQuotaNotice.pooled(refillsAt: AIQuotaNotice.refillsAt)
        case .signIn: AISource.signInNotice
        case .cloud: String(localized: "Musubi in group chats needs Cloud AI")
        }
    }

    var action: String? {
        switch self {
        case .quota, .quotaPool: nil
        case .signIn: String(localized: "Sign In")
        case .cloud: String(localized: "Settings")
        }
    }
}
