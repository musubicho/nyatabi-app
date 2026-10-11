import LedgerDomain
import LedgerPersistence
import SwiftUI

struct MoveExpenseConfirmView: View {
    let plan: MovePlan
    let summary: MoveExpenseSummary
    let onConfirm: (Set<EntityID>) -> Void

    @State private var leftOut: Set<EntityID> = []

    var body: some View {
        List {
            Section("Members") {
                ForEach(plan.people) { person in
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        HStack {
                            Text(person.name).font(.body.weight(.medium)).lineLimit(1)
                            Spacer(minLength: Spacing.s)
                            Text(status(person)).font(.footnote).foregroundStyle(.secondary)
                        }
                        if person.canLeaveOut {
                            HStack(spacing: Spacing.s) {
                                Spacer(minLength: 0)
                                Button("Leave \(person.name) out") { leftOut.insert(person.id) }
                                    .buttonStyle(.capsule(leftOut.contains(person.id) ? .tint : .neutral))
                                Button("Add as guest") { leftOut.remove(person.id) }
                                    .buttonStyle(.capsule(leftOut.contains(person.id) ? .neutral : .tint))
                            }
                            .controlSize(.small)
                        }
                    }
                    .listRowBackground(Color.cardBackground)
                }
            }
            if summary.total.currency != plan.target.settlementCurrency {
                Section("Amount") {
                    HStack {
                        Text("Stays in \(summary.total.currency)")
                        Spacer(minLength: Spacing.s)
                        Text(verbatim: plan.settlementEstimate.map { "≈ \($0.formatted)" } ?? summary.total.formatted)
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.cardBackground)
                }
            }
            if !notes.isEmpty {
                Section {
                    ForEach(notes, id: \.self) { Text($0).font(.subheadline).listRowBackground(Color.cardBackground) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
        .navigationTitle(summary.merchant)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button { onConfirm(leftOut) } label: {
                Text("Move to “\(plan.target.name)”").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.s)
        }
    }

    private func status(_ person: MovePlan.Person) -> String {
        if person.isInTarget { return String(localized: "In the ledger") }
        if leftOut.contains(person.id) { return String(localized: "Left out") }
        return person.canLeaveOut ? String(localized: "Not in this ledger") : String(localized: "Joins as a guest")
    }

    private var notes: [String] {
        var notes: [String] = []
        if let title = plan.unlinkedPlanTitle { notes.append(String(localized: "No longer linked to the plan “\(title)”")) }
        if plan.isOutsideTripDates { notes.append(String(localized: "The date is outside this trip")) }
        if summary.carriesExtras { notes.append(String(localized: "Its receipt and place move with it")) }
        return notes
    }
}
