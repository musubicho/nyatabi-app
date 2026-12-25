import LedgerDomain
import LedgerPersistence
import UIKit

extension ChatViewController {
    func expenseBackfillConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            let card = Result { try session.store.expenseBackfill(messageId: message.id) }
            cell.contentConfiguration = ExpenseBackfillCardConfiguration(
                id: message.id, readOnly: isReadOnlyLedger, accepting: acceptingProposal == message.id, state: message.proposalState ?? .dismissed,
                card: card, recorded: (try? card.get()).map(recordedAmounts) ?? [:],
                onAccept: { [weak self] entries in self?.acceptExpenseBackfill(message, entries: entries) },
                onDismiss: { [weak self] in self?.session.dismiss(message) },
                onUndo: { [weak self] in self?.undoExpenseBackfill(message) })
        }
    }

    private func recordedAmounts(_ card: ExpenseBackfillCard) -> [Int: Money] {
        Dictionary(uniqueKeysWithValues: (card.proposal.outcome?.created ?? []).compactMap { item in
            (try? session.store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: item.expenseId) })?.map { (item.stay, $0.total) }
        })
    }

    func acceptExpenseBackfill(_ message: Message, entries: [ExpenseBackfillEntry]) {
        guard acceptingProposal == nil else { return }
        view.endEditing(true)
        acceptingProposal = message.id
        refreshPlaceRow(for: message.id)
        Task {
            defer {
                acceptingProposal = nil
                refreshPlaceRow(for: message.id)
            }
            await session.syncCards()
            do { try session.acceptExpenseBackfill(message, entries: entries) } catch { showFailure(String(localized: "Couldn't record the expenses"), error) }
        }
    }

    func undoExpenseBackfill(_ message: Message) {
        guard acceptingProposal == nil else { return }
        acceptingProposal = message.id
        refreshPlaceRow(for: message.id)
        defer {
            acceptingProposal = nil
            refreshPlaceRow(for: message.id)
        }
        do { try session.undoExpenseBackfill(message) } catch { showFailure(String(localized: "Couldn't undo the changes"), error) }
    }
}
