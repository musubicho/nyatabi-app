import LedgerDomain
import SwiftUI

struct LedgerHomeRow: Identifiable {
    enum Tone { case owe, receive, neutral, warning }
    struct Face: Hashable { var name: String; var avatar: String? }

    var ledger: Ledger
    var members: Int
    var total: Money
    var status: String
    var tone: Tone
    var net: Money?
    var today: Money
    var todayCount = 0
    var faces: [Face] = []
    var lastMerchant: String?
    var expenseCount: Int
    var firstAt: Date?
    var lastAt: Date?
    var touchedAt: Date
    var isReadOnly = false
    var plans: [Plan] = []
    var id: EntityID { ledger.id }
}

struct LedgerHomeRowView: View {
    var row: LedgerHomeRow

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image("cover-" + LedgerCovers.cover(type: row.ledger.type, name: row.ledger.name))
                .resizable()
                .scaledToFit()
                .frame(width: 40, height: 40)
                .saturation(isArchived ? 0 : 1)
                .opacity(isArchived ? 0.6 : 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.ledger.name).font(.body.weight(.semibold)).lineLimit(1)
                Text(meta).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Spacing.s)
            if isArchived {
                Text(row.total.formatted).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.secondary)
                SettledStamp(size: 30)
            } else {
                VStack(alignment: .trailing, spacing: 2) {
                    if let net = row.net, row.tone == .owe || row.tone == .receive {
                        Text(Money(minor: abs(net.minor), currency: net.currency).formatted)
                            .font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(statusColor)
                        Text(row.tone == .owe ? "你应付" : "你应收").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(row.status).font(.subheadline).foregroundStyle(statusColor)
                    }
                }
                .lineLimit(1)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, Spacing.m)
        .contentShape(Rectangle())
    }

    private var isArchived: Bool { row.ledger.archivedAt != nil }

    private var meta: String {
        var parts = ["\(row.members) 人"]
        if let first = row.firstAt, let last = row.lastAt {
            let calendar = Calendar.current
            let start = ExpenseDates.day(first)
            if calendar.isDate(first, inSameDayAs: last) {
                parts.append(start)
            } else if calendar.isDate(first, equalTo: last, toGranularity: .month) {
                parts.append("\(start) – \(calendar.component(.day, from: last))日")
            } else {
                parts.append("\(start) – \(ExpenseDates.day(last))")
            }
        }
        if row.expenseCount > 0 { parts.append("\(row.expenseCount) 笔") }
        return parts.joined(separator: " · ")
    }

    private var statusColor: Color {
        switch row.tone {
        case .owe: .accentColor
        case .receive: .matcha
        case .warning: .orange
        case .neutral: .secondary
        }
    }
}

