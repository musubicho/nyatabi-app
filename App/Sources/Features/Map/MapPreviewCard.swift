import LedgerDomain
import LedgerPersistence
import SwiftUI

struct MapPreviewCard: View {
    var pin: LedgerPersistence.MapPin
    var settlementCurrency: String?
    var rates: [String: Decimal]
    var myParticipantId: EntityID?
    var onSelectExpense: (EntityID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: Spacing.m) {
                if pin.expenses.count == 1, let expense = pin.expenses.first {
                    Button { onSelectExpense(expense.expenseId) } label: { title }
                        .buttonStyle(.plain)
                } else {
                    title
                }
                DirectionsMenu(directions: MapsDirections(destination: pin.place)) {
                    MusubiIcon(symbol: "arrow.triangle.turn.up.right.diamond", size: 20).frame(width: 22, height: 22)
                }
                .buttonStyle(.glass).buttonBorderShape(.circle)
                .accessibilityLabel("Directions")
            }
            if pin.expenses.count == 1, let expense = pin.expenses.first {
                singleContent(expense)
            } else {
                multiContent
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var title: some View {
        Text(placeTitle)
            .font(.headline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }

    private var placeTitle: String {
        if let branch = pin.place.branch, !branch.isEmpty {
            return "\(pin.place.name) \(branch)"
        }
        return pin.place.name
    }

    private func singleContent(_ expense: LedgerPersistence.MapPin.ExpenseRef) -> some View {
        Button { onSelectExpense(expense.expenseId) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(timeLabel(expense))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(money(expense).formatted)
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                    if let converted = convertedMoney(expense) {
                        Text("≈ \(converted.formatted)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Text(payerLabel(expense))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var multiContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(pin.expenses, id: \.expenseId) { expense in
                Button { onSelectExpense(expense.expenseId) } label: {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(expense.merchant)
                                .font(.subheadline)
                            Text(timeLabel(expense))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(money(expense).formatted)
                            .font(.subheadline)
                            .monospacedDigit()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Divider()
            HStack {
                Text("Total")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(totalLabel)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
        }
    }

    private var totalLabel: String {
        if let total = pin.total { return total.formatted }
        let currencies = Set(pin.expenses.map(\.currency))
        guard let currency = currencies.count == 1 ? currencies.first : nil else { return "-" }
        return Money(minor: pin.expenses.reduce(0) { $0 + $1.totalMinor }, currency: currency).formatted
    }

    private func money(_ expense: LedgerPersistence.MapPin.ExpenseRef) -> Money {
        Money(minor: expense.totalMinor, currency: expense.currency)
    }

    private func convertedMoney(_ expense: LedgerPersistence.MapPin.ExpenseRef) -> Money? {
        guard let settlementCurrency, expense.currency != settlementCurrency, let rate = rates[expense.currency] else { return nil }
        return money(expense).converted(to: settlementCurrency, rate: rate)
    }

    private func payerLabel(_ expense: LedgerPersistence.MapPin.ExpenseRef) -> String {
        let isMe = myParticipantId != nil && expense.payerParticipantIds == [myParticipantId]
        let paidPrefix = isMe ? String(localized: "You paid") : String(localized: "Paid by \(expense.payerNames)")
        if let treater = expense.treaterName { return TreatText.whole(treater, count: expense.presentCount) }
        return switch expense.consumerCount {
        case 0: isMe ? String(localized: "You") : expense.payerNames
        case 1: String(localized: "\(paidPrefix) · personal")
        default: String(localized: "\(paidPrefix) · shared by \(expense.presentCount)")
        }
    }

    private func timeLabel(_ expense: LedgerPersistence.MapPin.ExpenseRef) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        style.timeZone = TimeZone(identifier: expense.timeZone) ?? .current
        return expense.occurredAt.formatted(style)
    }
}
