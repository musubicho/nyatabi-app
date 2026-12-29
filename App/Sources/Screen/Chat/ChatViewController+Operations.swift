import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

// tools.run's messages: the record line of a direct operation (Undo until the next message) and the generic confirm card. Both run
// through OperationRegistry, the same code the assistant's call used.
extension ChatViewController {
    func operationDoneConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            let record = OperationRecord(message.payload)
            cell.contentConfiguration = OperationDoneConfiguration(
                line: record.line, state: message.proposalState ?? .accepted, undoFailed: record.undoFailed,
                undoable: record.hasUndo && (record.device == nil || record.device == session.store.actorId.description),
                running: acceptingProposal == message.id,
                onUndo: { [weak self] in self?.undoOperation(message) })
        }
    }

    func operationProposalConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            let record = OperationRecord(message.payload)
            let ledgerId = operationLedgerId(message)
            let ledger = ledgerId.flatMap { id in try? session.store.writer.read { try Ledger.fetchOne($0, key: id.description) } }
            let labels = OperationLabels.card(record.id, args: record.args, isTrip: ledger?.isTrip ?? true, settlement: ledger?.settlementCurrency)
            let gone = message.targetLedgerId != nil && (ledger == nil || ledger?.deletedAt != nil)
            cell.contentConfiguration = ActionCardConfiguration(
                title: labels.title, symbol: labels.symbol, lines: [ledger?.name, operationSubject(record), labels.detail].compactMap { $0 },
                blocked: gone ? String(localized: "This ledger is no longer available.") : nil, button: labels.button,
                doneText: record.doneLine ?? labels.done, again: nil, state: message.proposalState ?? .dismissed, running: acceptingProposal == message.id,
                onRun: { [weak self] in self?.confirmOperation(message) }, onDismiss: { [weak self] in self?.session.dismiss(message) })
        }
    }

    private func operationLedgerId(_ message: Message) -> EntityID? { message.targetLedgerId ?? session.scope.ledger?.id }

    // The plan a card is about, by name, so the user sees which one before confirming.
    private func operationSubject(_ record: OperationRecord) -> String? {
        if let id = (record.args["plan"] as? String).flatMap(EntityID.init) {
            return try? session.store.writer.read { try Plan.fetchOne($0, key: id.description)?.title }
        }
        return nil
    }

    private func undoOperation(_ message: Message) {
        operating(message, kind: .operationDone, failure: String(localized: "Couldn't undo")) { [self] in
            try await OperationRegistry.undo(messageId: message.id, store: session.store, ledgerId: operationLedgerId(message), presenter: self)
        }
    }

    private func confirmOperation(_ message: Message) {
        operating(message, kind: .operationProposal, failure: String(localized: "Couldn't finish")) { [self] in
            let context = OperationContext(store: session.store, ledgerId: operationLedgerId(message), presenter: self)
            let (id, outcome) = try await OperationRegistry.confirm(messageId: message.id, store: session.store, ledgerId: context.ledgerId, presenter: self)
            // A confirmed operation that can be taken back offers it for a moment, as its own screen does (delete: Home's toast).
            guard let record = outcome.undo else { return }
            Toast.show(outcome.line, action: String(localized: "Undo")) { [weak self] in
                Task { @MainActor in
                    do { try await OperationRegistry.revert(id, record: record, context: context) } catch { self?.showFailure(String(localized: "Couldn't undo"), error) }
                }
            }
        }
    }

    // One operation at a time from this page, with the card's buttons off while it runs.
    private func operating(_ message: Message, kind: MessageKind, failure: String, _ work: @escaping @MainActor () async throws -> Void) {
        guard acceptingProposal == nil else { return }
        acceptingProposal = message.id
        reconfigure(kind: kind)
        Task {
            defer {
                acceptingProposal = nil
                reconfigure(kind: kind)
            }
            do { try await work() } catch { showFailure(failure, error) }
        }
    }
}
