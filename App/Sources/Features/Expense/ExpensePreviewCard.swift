import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ExpensePreviewCard: View {
    let detail: ExpenseDetail
    let receiptCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.m) {
                IconTile(symbol: CategoryStyle.symbol(for: detail.expense.category, merchant: detail.expense.merchant),
                         color: Color(uiColor: CategoryStyle.color(for: detail.expense.category)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail.expense.merchant).font(.body.weight(.medium)).lineLimit(1)
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text(detail.total.formatted).font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit()
                if let settled = detail.settled(detail.total.minor) {
                    Text(verbatim: "≈ \(settled.formatted)").font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: Spacing.s) {
                fact("Paid by", payers)
                if detail.shares.count > 1 { fact("Split", shares) }
                if let place { fact("Place", place) }
                if receiptCount > 0 { fact("Receipt", String(localized: "\(receiptCount) attached")) }
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground)
    }

    private func fact(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: Spacing.s)
            Text(value).monospacedDigit().lineLimit(1)
        }
        .font(.subheadline)
    }

    private var subtitle: String {
        let zone = TimeZone(identifier: detail.expense.timeZone) ?? .current
        let date = ExpenseDates.label(detail.expense.occurredAt, detail.expense.endsAt, timeZone: zone)
        return [CategoryPresets.displayName(for: detail.expense.category), date].compactMap { $0 }.joined(separator: " · ")
    }

    private var payers: String {
        let names = detail.payments.map(\.participantName).joined(separator: ", ")
        guard detail.payments.count == 1, let last4 = detail.payments[0].cardLast4 else { return names }
        return [names, [detail.payments[0].cardNetwork?.label, "••" + last4].compactMap { $0 }.joined(separator: " ")].joined(separator: " · ")
    }

    private var shares: String {
        let amounts = Set(detail.shares.map(\.owedMinor))
        if detail.shares.count > 2, amounts.count == 1, let each = amounts.first {
            return String(localized: "\(detail.shares.count) people · \(detail.money(each).formatted) each")
        }
        guard detail.shares.count <= 2 else { return String(localized: "\(detail.shares.count) people") }
        return detail.shares.map { "\($0.participantName) \(detail.money($0.owedMinor).formatted)" }.joined(separator: " · ")
    }

    private var place: String? {
        guard detail.expense.placeId != nil, let place = detail.place else { return nil }
        return place.name.isEmpty ? place.address : place.name
    }
}
