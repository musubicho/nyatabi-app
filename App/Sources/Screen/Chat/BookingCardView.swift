import LedgerDomain
import LedgerPersistence
import SwiftUI

struct BookingCardView: View {
    var state: ProposalState
    var proposal: Result<BookingProposal, Error>
    var payment: Result<ProposalPreview, Error>?
    var myName: String?
    var error: String?
    var onAccept: () -> Void
    var onRevise: () -> Void
    var onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            switch proposal {
            case .success(let proposal):
                Label(payment == nil ? "Booking" : "Plan + Expense", systemImage: "ticket")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    BookingPlanRow(kind: proposal.booking.kind, title: Self.title(proposal), detail: Self.detail(proposal.booking))
                    switch payment {
                    case .success(let payment):
                        Divider().padding(.leading, 44)
                        BookingPaymentRow(payment: payment, kind: proposal.booking.kind, myName: myName)
                    case .failure(let error):
                        Divider().padding(.leading, 44)
                        warning(error.localizedDescription).padding(.vertical, Spacing.s)
                    case nil:
                        EmptyView()
                    }
                }
                if let error, state == .pending { warning(error).accessibilityIdentifier("booking-error") }
                footer
            case .failure(let error):
                warning(error.localizedDescription)
            }
        }
        .padding(Spacing.l)
        .chatCard()
        .opacity(state == .dismissed ? 0.55 : 1)
        .padding(.vertical, 4)
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange)
    }

    @ViewBuilder
    private var footer: some View {
        switch state {
        case .pending:
            HStack(spacing: Spacing.s) {
                Spacer(minLength: 0)
                Button("Change", action: onRevise).buttonStyle(.glass).accessibilityIdentifier("booking-revise")
                Button("Confirm", action: onAccept).buttonStyle(.glassProminent).accessibilityIdentifier("booking-accept")
            }
        case .accepted:
            HStack {
                Label([String(localized: "Plan updated"), (try? payment?.get()).map { String(localized: "Recorded \($0.total.formatted)") }].compactMap { $0 }.joined(separator: " · "), systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.matcha)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("booking-accepted")
                Spacer()
                Button("Open", action: onOpen).buttonStyle(.glass).accessibilityIdentifier("booking-open")
            }
        case .dismissed:
            Text("Dismissed").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    static func title(_ proposal: BookingProposal) -> String {
        let title = proposal.booking.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let plan = proposal.plan?.trimmingCharacters(in: .whitespacesAndNewlines) else { return String(localized: "New plan · \(title)") }
        return plan.lowercased() == title.lowercased() ? title : "\(plan) → \(title)"
    }

    static func detail(_ booking: PlanDraftInput) -> String {
        func day(_ date: String?) -> String? {
            date.map { date in
                let parts = date.split(separator: "-").compactMap { Int($0) }
                return parts.count == 3 ? "\(parts[1])/\(parts[2])" : date
            }
        }
        let start = day(booking.startDate)
        let end = day(booking.endDate).flatMap { $0 == start ? nil : $0 }
        let dates = [start, end].compactMap { $0 }.joined(separator: "–")
        let times = [booking.startTime, booking.endTime].compactMap { $0 }.joined(separator: "–")
        let confirmation = booking.confirmation.flatMap { $0.isEmpty ? nil : String(localized: "Confirmation \($0)") }
        return [dates, times.isEmpty ? nil : times, confirmation].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct BookingPlanRow: View {
    var kind: PlanKind
    var title: String
    var detail: String

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            PlanTile(kind: kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Spacing.s)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("booking-plan")
    }
}

struct BookingPaymentRow: View {
    var payment: ProposalPreview
    var kind: PlanKind
    var myName: String?

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            IconTile(symbol: CategoryStyle.symbol(for: payment.category), color: Color(uiColor: CategoryStyle.color(for: payment.category)))
            VStack(alignment: .leading, spacing: 2) {
                Text("Prepaid \(payment.total.formatted)").font(.body.weight(.medium)).monospacedDigit()
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Spacing.s)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("booking-payment")
    }

    private var detail: String {
        let payer = payment.payer == myName ? String(localized: "You paid") : String(localized: "\(payment.payer) paid")
        let split = payment.lines.count == 1 ? payment.lines.first.map(ProposalCardView.shortSplit) : String(localized: "\(payment.lines.count) items")
        return [payer, split, String(localized: "Linked to this \(PlanStyle.label(for: kind).localizedLowercase)")].compactMap { $0 }.joined(separator: " · ")
    }
}
