import LedgerDomain
import LedgerPersistence
import UIKit

extension ChatViewController {
    func expenseChangesConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            cell.contentConfiguration = ExpenseChangesCardConfiguration(
                id: message.id, readOnly: isReadOnlyLedger, accepting: acceptingProposal == message.id, state: message.proposalState ?? .dismissed,
                plan: Result { try session.store.expenseChangePlan(messageId: message.id) },
                onAccept: { [weak self] selected in self?.acceptExpenseChanges(message, selected: selected) },
                onDismiss: { [weak self] in self?.session.dismiss(message) },
                onUndo: { [weak self] in self?.undoExpenseChanges(message) })
        }
    }

    // One answer at a time: the buttons stay disabled until this one lands, so a second tap cannot report a false failure.
    func acceptExpenseChanges(_ message: Message, selected: Set<Int>) {
        guard acceptingProposal == nil else { return }
        acceptingProposal = message.id
        refreshPlaceRow(for: message.id)
        Task {
            defer {
                acceptingProposal = nil
                refreshPlaceRow(for: message.id)
            }
            await session.syncCards()
            do { try session.acceptExpenseChanges(message, selected: selected) } catch { showFailure(String(localized: "Couldn't change the expenses"), error) }
        }
    }

    func undoExpenseChanges(_ message: Message) {
        guard acceptingProposal == nil else { return }
        acceptingProposal = message.id
        refreshPlaceRow(for: message.id)
        defer {
            acceptingProposal = nil
            refreshPlaceRow(for: message.id)
        }
        do { try session.undoExpenseChanges(message) } catch { showFailure(String(localized: "Couldn't undo the changes"), error) }
    }
}
