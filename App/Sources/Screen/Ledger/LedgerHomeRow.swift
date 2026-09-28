import LedgerDomain
import SwiftUI

struct LedgerHomeRow: Identifiable {
    enum Tone { case owe, receive, neutral, warning }

    var ledger: Ledger
    var members: Int
    var total: Money
    var status: String
    var tone: Tone
    var expenseCount: Int
    var firstAt: Date?
    var lastAt: Date?
    var touchedAt: Date
    var id: EntityID { ledger.id }
}

struct LedgerHomeRowView: View {
    var row: LedgerHomeRow

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: isTrip ? "suitcase.rolling.fill" : "book.closed.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                    Text(row.total.formatted).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                    Text(row.status).font(.caption).foregroundStyle(statusColor).monospacedDigit()
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, Spacing.m)
        .contentShape(Rectangle())
    }

    private var isArchived: Bool { row.ledger.archivedAt != nil }
    private var isTrip: Bool { row.ledger.type == "trip" }
    private var tint: Color { isArchived ? .secondary : isTrip ? .accentColor : .kin }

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

