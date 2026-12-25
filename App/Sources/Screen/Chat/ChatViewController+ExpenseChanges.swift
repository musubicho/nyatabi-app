import LedgerDomain
import LedgerPersistence
import SwiftUI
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
            let moves = selected.sorted().compactMap { index in
                (try? session.store.expenseChangeMovePlan(messageId: message.id, index: index)).flatMap { $0 }.map { (index, $0) }
            }
            var leavingOut: [Int: Set<EntityID>] = [:]
            for (index, plan) in moves where plan.needsConfirmation {
                guard let leftOut = await confirmMove(plan, message: message, index: index) else { return }
                leavingOut[index] = leftOut
            }
            await session.syncCards()
            do {
                try session.acceptExpenseChanges(message, selected: selected, leavingOut: leavingOut)
            } catch {
                showFailure(String(localized: "Couldn't change the expenses"), error)
                return
            }
            for (_, plan) in moves {
                if let currency = moveCurrency(message, plan: plan) { _ = try? await ExpenseRateCompletion.ensure(currency: currency, ledgerId: plan.target.id, from: self) }
            }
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

    // The ledger's own move confirmation, for someone missing in the target; nil when the user backs out.
    private func confirmMove(_ plan: MovePlan, message: Message, index: Int) async -> Set<EntityID>? {
        guard let summary = moveSummary(message, index: index) else { return nil }
        return await withCheckedContinuation { continuation in
            let answer = MoveAnswer(continuation)
            weak var sheet: UIViewController?
            let finish: (Set<EntityID>?) -> Void = { value in
                sheet?.dismiss(animated: true)
                answer.resume(value)
            }
            let view = NavigationStack {
                MoveExpenseConfirmView(plan: plan, summary: summary) { finish($0) }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { finish(nil) } } }
            }
            let controller = UIHostingController(rootView: view)
            controller.view.backgroundColor = .pageBackground
            controller.isModalInPresentation = true
            sheet = controller
            present(controller, animated: true)
        }
    }

    private func moveSummary(_ message: Message, index: Int) -> MoveExpenseSummary? {
        guard let card = try? ExpenseChangesProposal.decode(message.payload ?? ""), card.changes.indices.contains(index),
              let id = card.changes[index].expenseId.flatMap(EntityID.init),
              let detail = try? session.store.writer.read({ try LedgerStore.fetchExpenseDetail($0, expenseId: id) }) else { return nil }
        return MoveExpenseSummary(merchant: detail.expense.merchant, category: detail.expense.category, total: detail.total, ledgerName: "",
                                  shareCount: detail.shares.count, carriesExtras: detail.expense.placeId != nil)
    }

    private func moveCurrency(_ message: Message, plan: MovePlan) -> String? {
        guard let card = try? ExpenseChangesProposal.decode(message.payload ?? "") else { return nil }
        for change in card.changes where change.op == .move {
            if let id = change.expenseId.flatMap(EntityID.init), let expense = try? session.store.writer.read({ try Expense.fetchOne($0, key: id.description) }),
               expense.currency != plan.target.settlementCurrency { return expense.currency }
        }
        return nil
    }
}

// Resumes once, whichever of Move or Cancel comes first.
@MainActor private final class MoveAnswer {
    private var continuation: CheckedContinuation<Set<EntityID>?, Never>?

    init(_ continuation: CheckedContinuation<Set<EntityID>?, Never>) { self.continuation = continuation }

    func resume(_ value: Set<EntityID>?) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}
