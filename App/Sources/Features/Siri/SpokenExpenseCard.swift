import AppIntents
import LedgerDomain
import LedgerPersistence
import SwiftUI

struct SpokenExpenseCard: View {
    let job: SpokenExpenseJob?
    let summary: ExpenseDetail?
    let problem: String?
    let ledgerId: EntityID?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if let problem {
                Text(problem).font(.subheadline)
                if let ledgerId {
                    Button(intent: OpenTripIntent(ledgerId: ledgerId)) { Text("Open Nyatabi") }
                        .buttonStyle(.capsule(.primary))
                        .controlSize(.small)
                }
            } else if let job {
                content(job)
            } else {
                Text("This expense is gone.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func content(_ job: SpokenExpenseJob) -> some View {
        switch job.state {
        case .pending:
            HStack(spacing: Spacing.s) {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 16, height: 16)
                Text("Logging…").font(.subheadline.weight(.medium))
            }
            said(job)
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(.red)
            said(job)
            Button(intent: EditSpokenExpenseIntent(ledgerId: job.ledgerId, expenseId: nil)) { Text("Open Nyatabi") }
                .buttonStyle(.capsule(.primary))
                .controlSize(.small)
        case .saved(let reply):
            if let summary {
                logged(job, summary: summary, reply: reply)
            } else {
                Text("Undone").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                said(job)
            }
        }
    }

    @ViewBuilder private func logged(_ job: SpokenExpenseJob, summary: ExpenseDetail, reply: String) -> some View {
        HStack(spacing: Spacing.m) {
            MusubiIcon(symbol: CategoryStyle.symbol(for: summary.expense.category, merchant: summary.expense.merchant), size: 24)
                .frame(width: 32, height: 32)
                .background(MusubiIcon.tileBackground, in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.expense.merchant).font(.body.weight(.medium)).lineLimit(1)
                Text(summary.total.formatted)
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .monospacedDigit()
            }
        }
        VStack(alignment: .leading, spacing: Spacing.xs) {
            fact("Paid by", summary.payments.map(\.participantName).joined(separator: ", "))
            if summary.shares.count > 1 { fact("Split", Self.split(summary)) }
        }
        if !reply.isEmpty {
            Text(reply).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
        }
        HStack(spacing: Spacing.s) {
            Spacer()
            Button(intent: UndoSpokenExpenseIntent(expenseId: job.id)) { Text("Undo") }
                .buttonStyle(.capsule(.tint))
            Button(intent: EditSpokenExpenseIntent(ledgerId: job.ledgerId, expenseId: job.id)) { Text("Edit") }
                .buttonStyle(.capsule(.neutral))
        }
        .controlSize(.small)
    }

    private func fact(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Text(title).foregroundStyle(.secondary)
            Text(value).lineLimit(2)
        }
        .font(.footnote)
    }

    private static func split(_ detail: ExpenseDetail) -> String {
        let names = detail.shares.map(\.participantName).joined(separator: ", ")
        let amounts = Set(detail.shares.map(\.owedMinor))
        guard amounts.count == 1, let each = amounts.first else {
            return detail.shares.map { "\($0.participantName) \(detail.money($0.owedMinor).formatted)" }.joined(separator: " · ")
        }
        return "\(names) · " + String(localized: "\(detail.money(each).formatted) each")
    }

    private func said(_ job: SpokenExpenseJob) -> some View {
        Text("“\(job.text)”").font(.footnote).foregroundStyle(.secondary).lineLimit(3)
    }
}
