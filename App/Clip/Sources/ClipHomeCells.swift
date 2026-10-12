import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ClipBalanceCard: View {
    var state: ClipTripState

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if let name = state.myName {
                Text("My balance · \(name)").font(.subheadline).foregroundStyle(.secondary)
            }
            headline
            if let balance = state.balance, !balance.lines.isEmpty {
                Divider()
                ForEach(balance.lines, id: \.counterpart) { line in
                    HStack(spacing: Spacing.s) {
                        AvatarView(name: state.name(line.counterpart), avatar: avatar(line.counterpart), size: 28)
                        Text(counterpartLabel(line)).font(.subheadline)
                        Spacer()
                        Text(money(line.minor)).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
                    }
                }
            }
            if !state.settlement.missingRates.isEmpty {
                Text("Some currencies don't have an exchange rate yet, so they aren't counted.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, Spacing.s)
    }

    @ViewBuilder private var headline: some View {
        switch state.balance?.state {
        case let .owes(minor)?:
            amountLine(String(localized: "You owe"), minor, color: .accentColor)
        case let .receives(minor)?:
            amountLine(String(localized: "You're owed"), minor, color: .matcha)
        case .settled?:
            Text("All settled").font(.system(.title2, design: .rounded, weight: .bold))
        case nil:
            Text("Pick who you are to see your balance.").font(.body).foregroundStyle(.secondary)
        }
    }

    private func amountLine(_ label: String, _ minor: Int64, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.body.weight(.medium))
            Text(money(minor)).font(.system(size: 40, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.5)
        }
    }

    private func counterpartLabel(_ line: PersonalBalance.Line) -> String {
        let name = state.name(line.counterpart)
        if case .receives = state.balance?.state { return String(localized: "\(name) pays you") }
        return String(localized: "You pay \(name)")
    }

    private func avatar(_ id: EntityID) -> String? {
        state.participants.first { $0.id == id }?.avatar
    }

    private func money(_ minor: Int64) -> String {
        Money(minor: minor, currency: state.settlement.currency).formatted
    }
}

struct ClipExpenseRow: View {
    var row: LedgerRow
    var share: Int64?

    var body: some View {
        HStack(spacing: Spacing.m) {
            IconTile(symbol: symbol, color: Color(uiColor: color))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).lineLimit(1)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Spacing.s)
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.total.formatted).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
                if let share {
                    Text("Me \(Money(minor: share, currency: row.currency).formatted)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    private var symbol: String {
        row.kind == .transfer ? "arrow.left.arrow.right" : CategoryStyle.symbol(for: row.category, merchant: row.merchant)
    }

    private var color: UIColor {
        row.kind == .transfer ? .matcha : CategoryStyle.color(for: row.category)
    }

    private var title: String {
        if !row.merchant.isEmpty { return row.merchant }
        return CategoryPresets.displayName(for: row.category) ?? String(localized: "Expense")
    }

    private var subtitle: String {
        if row.kind == .transfer { return String(localized: "Repayment") }
        if row.consumerCount > 1 { return String(localized: "\(row.payerNames) paid · split \(row.consumerCount) ways") }
        return String(localized: "\(row.payerNames) paid")
    }
}
