import LedgerDomain
import LedgerPersistence
import SwiftUI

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
        let split = payment.lines.count == 1 ? payment.lines.first?.shortSplit : String(localized: "\(payment.lines.count) items")
        return [payer, split, String(localized: "Linked to this \(PlanStyle.label(for: kind).localizedLowercase)")].compactMap { $0 }.joined(separator: " · ")
    }
}
