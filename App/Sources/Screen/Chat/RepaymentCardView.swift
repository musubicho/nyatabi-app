import LedgerDomain
import LedgerPersistence
import SwiftUI

struct RepaymentCardView: View {
    var state: ProposalState
    var repayment: Result<RepaymentProposal.Resolved, Error>
    var names: [EntityID: String]
    var onAccept: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Repayment", systemImage: "arrow.left.arrow.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            switch repayment {
            case .success(let repayment):
                HStack(alignment: .firstTextBaseline) {
                    Text("\(names[repayment.from] ?? "") → \(names[repayment.to] ?? "")")
                        .font(.headline)
                    Spacer()
                    Text(repayment.amount.formatted)
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                }
                if let note = repayment.note, !note.isEmpty {
                    Text(note)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            case .failure(let error):
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            switch state {
            case .pending:
                HStack(spacing: Spacing.s) {
                    Spacer()
                    Button("Not Now", role: .cancel, action: onDismiss).buttonStyle(.glass)
                    if case .success = repayment {
                        Button("Record Repayment", action: onAccept).buttonStyle(.glassProminent)
                    }
                }
            case .accepted:
                Label("Repayment recorded", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.matcha)
            case .dismissed:
                Text("Dismissed")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .chatCard()
        .opacity(state == .dismissed ? 0.55 : 1)
        .padding(.vertical, 4)
    }
}
