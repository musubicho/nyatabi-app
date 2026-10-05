import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

extension ChatViewController {
    func planRow(for message: Message, ledger: Ledger?, occurredAt: Date) -> ProposalPlanRow? {
        guard let ledger, ledger.isTrip else { return nil }
        let store = session.store
        let plans = (try? store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }) ?? []
        switch message.proposalState {
        case .accepted:
            let planId = message.expenseId.flatMap { id in try? store.writer.read { try Expense.fetchOne($0, key: id.description)?.planId } }
            return plans.first { $0.id == planId }.map { .fixed($0) }
        case .pending, .drafting:
            return .pending(decodedProposal(message), plans: plans, ledger: ledger, occurredAt: occurredAt, choice: planOverrides[message.id])
        default:
            return nil
        }
    }

    func selectPlan(_ plan: Plan?, for message: Message) {
        planOverrides[message.id] = plan.map { .plan($0.id) } ?? .declined
        refreshPlaceRow(for: message.id)
    }
}
