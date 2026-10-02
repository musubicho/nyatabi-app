import LedgerDomain
import SwiftUI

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

struct ProposalPlanValue: View {
    var row: ProposalPlanRow
    var onSelect: (Plan?) -> Void

    var body: some View {
        switch row {
        case .fixed(let plan):
            Text(ProposalPlanRow.label(plan))
        case .pending(let choices, let selected):
            Menu {
                ForEach(choices) { plan in
                    Button {
                        onSelect(plan)
                    } label: {
                        if plan.id == selected?.id {
                            Label(ProposalPlanRow.label(plan), systemImage: "checkmark")
                        } else {
                            Text(ProposalPlanRow.label(plan))
                        }
                    }
                }
                Button("No plan") { onSelect(nil) }
                    .accessibilityIdentifier("proposal-plan-none")
            } label: {
                HStack(spacing: Spacing.xs) {
                    Text(ProposalPlanRow.label(selected)).foregroundStyle(.primary).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("proposal-plan")
        }
    }
}
