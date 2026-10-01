import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

extension ChatViewController {
    func planRow(for message: Message, ledger: Ledger?, occurredAt: Date) -> ProposalPlanRow? {
        guard let ledger, ledger.isTrip else { return nil }
        let store = AppServices.store
        let plans = (try? store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }) ?? []
        switch message.proposalState {
        case .accepted:
            let planId = message.expenseId.flatMap { id in try? store.writer.read { try Expense.fetchOne($0, key: id.description)?.planId } }
            return plans.first { $0.id == planId }.map { .fixed($0) }
        case .pending:
            let selected = switch planOverrides[message.id] {
            case .plan(let id): plans.first { $0.id == id }
            case .declined: nil as Plan?
            case nil: decodedProposal(message)?.matchPlan(in: plans)
            }
            let zone = ledger.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
            return .pending(choices: Plan.choices(on: occurredAt, in: zone, plans: plans, keeping: selected?.id), selected: selected)
        default:
            return nil
        }
    }

    func selectPlan(_ plan: Plan?, for message: Message) {
        planOverrides[message.id] = plan.map { .plan($0.id) } ?? .declined
        refreshPlaceRow(for: message.id)
    }
}
