import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

extension ChatViewController {
    // A read-only ledger's pending cards are history and take no taps, except an action card (export and reopen still run there,
    // and the card itself says when its action can't), a show_card card, whose screen buttons only navigate (it shows its settings as
    // text there), and tools.run's messages: undoing "mark done" is what reopens the ledger, and each operation refuses for itself.
    static func takesTaps(_ kind: MessageKind?, pending: Bool, readOnly: Bool) -> Bool {
        !(pending && readOnly) || [.actionProposal, .uiCard, .operationDone, .operationProposal].contains(kind)
    }

    func actionProposalConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            cell.contentConfiguration = actionCard(message)
        }
    }

    // The ledger as it is now: a home card names its own, a ledger chat's card acts on the chat's.
    private func actionLedger(_ message: Message) -> Ledger? {
        guard let id = message.targetLedgerId ?? session.scope.ledger?.id,
              let ledger = try? session.store.writer.read({ try Ledger.fetchOne($0, key: id.description) }), ledger.deletedAt == nil else { return nil }
        return ledger
    }

    private func blockedReason(_ proposal: ActionProposal, _ ledger: Ledger?) -> String? {
        ActionCardConfiguration.blocked(
            proposal, ledger: ledger,
            isOwner: ledger.map { (try? session.store.isOwner(ledgerId: $0.id)) ?? true } ?? true,
            viewOnly: ledger.map { id in (try? session.store.writer.read { try LedgerStore.isLedgerMembershipReadOnly($0, ledgerId: id.id) }) ?? false } ?? false,
            sampleData: DeveloperMode.isSandbox
        )
    }

    private func actionCard(_ message: Message) -> ActionCardConfiguration {
        let state = message.proposalState ?? .dismissed
        let running = acceptingProposal == message.id
        let onDismiss: @MainActor () -> Void = { [weak self] in self?.session.dismiss(message) }
        guard let proposal = try? ActionProposal.decode(message.payload ?? "") else {
            return ActionCardConfiguration(title: String(localized: "Action"), symbol: "ellipsis", lines: [], blocked: String(localized: "This card can't be read."),
                                           button: "", doneText: "", again: nil, state: state, running: running, onRun: {}, onDismiss: onDismiss)
        }
        let ledger = actionLedger(message)
        let text = Self.actionText(proposal, isTrip: ledger?.isTrip ?? true)
        var lines = [ledger?.name].compactMap { $0 }
        if let date = proposal.date { lines.append(String(localized: "Day route · \(date)")) }
        lines.append(text.detail)
        return ActionCardConfiguration(
            title: text.title, symbol: text.symbol, lines: lines, blocked: blockedReason(proposal, ledger), button: text.button, doneText: text.done,
            again: proposal.isRepeatable ? text.again : nil, state: state, running: running,
            onRun: { [weak self] in self?.runAction(message) }, onDismiss: onDismiss
        )
    }

    private static func actionText(_ proposal: ActionProposal, isTrip: Bool) -> (title: String, symbol: String, detail: String, button: String, done: String, again: String) {
        switch proposal.action {
        case .exportExcel:
            (String(localized: "Export Excel Spreadsheet"), "tablecells", String(localized: "Expenses, splits, and settlements as a spreadsheet to share or save."),
             String(localized: "Export"), String(localized: "Spreadsheet created"), String(localized: "Export Again"))
        case .inviteLink:
            (String(localized: "Invite Link"), "person.badge.plus",
             isTrip ? String(localized: "A link that lets someone join this trip.") : String(localized: "A link that lets someone join this ledger."),
             String(localized: "Share Link"), String(localized: "Link created"), String(localized: "Share Again"))
        case .shareItinerary:
            proposal.date == nil
                ? (String(localized: "Share Itinerary"), "map", String(localized: "A web page of the itinerary that updates as plans change."),
                   String(localized: "Share Link"), String(localized: "Link created"), String(localized: "Share Again"))
                : (String(localized: "Share Day Route"), "map", String(localized: "A web page of this day's route."),
                   String(localized: "Share Link"), String(localized: "Link created"), String(localized: "Share Again"))
        case .stopItineraryShares:
            (String(localized: "Stop Itinerary Shares"), "link", String(localized: "Every itinerary and day-route link for this trip stops working. Invitations are unaffected."),
             String(localized: "Stop Sharing"), String(localized: "Sharing stopped"), "")
        case .markDone:
            (String(localized: "Mark as Done"), "checkmark.circle",
             isTrip ? String(localized: "The trip becomes read-only. You can reopen it later.") : String(localized: "The ledger becomes read-only. You can reopen it later."),
             String(localized: "Mark as Done"), String(localized: "Marked as done"), "")
        case .reopen:
            (String(localized: "Reopen"), "arrow.uturn.backward",
             isTrip ? String(localized: "The trip takes new expenses and plans again.") : String(localized: "The ledger takes new expenses again."),
             String(localized: "Reopen"), String(localized: "Reopened"), "")
        }
    }

    // Runs the card's action on the tap, then records the answer. Nothing runs before this.
    private func runAction(_ message: Message) {
        guard acceptingProposal == nil, let proposal = try? ActionProposal.decode(message.payload ?? "") else { return }
        let ledger = actionLedger(message)
        guard let ledger, blockedReason(proposal, ledger) == nil else { return reconfigure(kind: .actionProposal) }
        let answer: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            do { try session.store.acceptAction(messageId: message.id) } catch { showFailure(String(localized: "Couldn't finish"), error) }
            reconfigure(kind: .actionProposal)
        }
        switch proposal.action {
        case .exportExcel:
            LedgerExportController.requireAccess(from: self) { [weak self] in
                guard let self, exportController == nil else { return }
                let controller = LedgerExportController()
                exportController = controller
                controller.start(from: self, ledger: ledger, destination: .share, created: answer) { [weak self] in self?.exportController = nil }
            }
        case .inviteLink:
            share(message, failure: String(localized: "Couldn't prepare the invitation"), then: answer) { try await InviteModel.makeLink(ledgerId: ledger.id) }
        case .shareItinerary:
            share(message, failure: String(localized: "Couldn't create the link"), then: answer) {
                try await JourneyShareManageController.makeLink(ledgerId: ledger.id, date: proposal.date)
            }
        case .stopItineraryShares:
            running(message) { [weak self] in
                do {
                    try await AppServices.relay.revokeJourneyShares(ledgerId: ledger.id)
                    Toast.show(String(localized: "All itinerary share links have been stopped."), style: .success)
                    answer()
                } catch { self?.showFailure(String(localized: "Couldn't stop sharing"), error) }
            }
        case .markDone:
            guard let row = try? session.store.writer.read({ try HomeRow.fetchAll($0, actorId: AppServices.actorId, ledgerId: ledger.id) }).first else { return }
            confirmArchive(row, done: answer)
        case .reopen:
            reopenLedger(ledger.id, done: answer)
        }
    }

    // A link action: makes the link with the card's buttons off, then opens the share sheet with it.
    private func share(_ message: Message, failure: String, then answer: @escaping @MainActor () -> Void, link: @escaping @MainActor () async throws -> URL) {
        running(message) { [weak self] in
            do {
                let url = try await link()
                guard let self else { return }
                let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                activity.popoverPresentationController?.sourceView = view
                activity.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
                present(activity, animated: true)
                answer()
            } catch { self?.showFailure(failure, error) }
        }
    }

    private func running(_ message: Message, _ work: @escaping @MainActor () async -> Void) {
        acceptingProposal = message.id
        reconfigure(kind: .actionProposal)
        Task {
            defer {
                acceptingProposal = nil
                reconfigure(kind: .actionProposal)
            }
            await work()
        }
    }
}
