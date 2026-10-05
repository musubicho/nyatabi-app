import LedgerDomain
import Foundation

enum ProposalPlanRow {
    case pending(choices: [Plan], selected: Plan?)
    case fixed(Plan)

    static func pending(_ proposal: ExpenseProposal?, plans: [Plan], ledger: Ledger, occurredAt: Date, choice: ProposalPlanChoice?) -> ProposalPlanRow {
        let selected = switch choice {
        case .plan(let id): plans.first { $0.id == id }
        case .declined: nil as Plan?
        case nil: proposal?.matchPlan(in: plans)
        }
        let zone = ledger.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        return .pending(choices: Plan.choices(on: occurredAt, in: zone, plans: plans, keeping: selected?.id), selected: selected)
    }

    static func label(_ plan: Plan?) -> String {
        plan.map { [$0.startTime, $0.title].compactMap { $0 }.joined(separator: " ") } ?? String(localized: "No plan")
    }
}
