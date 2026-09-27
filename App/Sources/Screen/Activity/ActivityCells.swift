import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ExpenseRowView: View {
    var row: ActivityRow

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            Image(systemName: row.kind == .transfer ? "arrow.left.arrow.right" : CategoryStyle.symbol(for: row.category))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(uiColor: CategoryStyle.color(for: row.category)))
                .frame(width: 32, height: 32)
                .background(Color(uiColor: CategoryStyle.color(for: row.category)).opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Text(row.merchant).font(.body.weight(.medium)).lineLimit(1)
                    Spacer(minLength: Spacing.xs)
                    Text(row.total.formatted).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit().fixedSize(horizontal: true, vertical: false)
                }
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if row.placeId != nil {
                    Label(placeLabel, systemImage: "mappin.and.ellipse")
                        .font(.caption).lineLimit(1)
                        .labelStyle(PlaceLabelStyle())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private struct PlaceLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: Spacing.xs) {
                configuration.icon.imageScale(.small)
                configuration.title
            }
        }
    }

    private var placeLabel: String {
        let names = [row.placeName, row.placeBranch].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !names.isEmpty { return names.joined(separator: " · ") }
        return row.placeAddress.flatMap { $0.isEmpty ? nil : $0 } ?? "已记录位置"
    }

    private var subtitle: String {
        let base = switch (row.kind, row.consumerCount) {
        case (.transfer, _): "还款"
        case (_, 0): row.payerNames
        case (_, 1): "\(row.payerNames) 支付 · 个人消费"
        default: "\(row.payerNames) 支付 · \(row.consumerCount) 人分摊"
        }
        guard let endsAt = row.endsAt else {
            return "\(base) · \(ExpenseDates.time(row.occurredAt, timeZone: TimeZone(identifier: row.timeZone) ?? .current))"
        }
        return "\(base) · \(ExpenseDates.label(row.occurredAt, endsAt, timeZone: TimeZone(identifier: row.timeZone) ?? .current))"
    }
}

struct LedgerSummaryCardsView: View {
    var total: Money
    var missingRates: [String]
    var expenseCount: Int
    var settlement: Settlement
    var myParticipantId: UUID?
    var onSettlement: () -> Void
    var onStats: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .top, spacing: Spacing.s) {
                card(title: balanceTitle, value: balanceValue, valueColor: balanceColor, footnote: pendingText, stamped: isSettled, action: onSettlement)
                card(title: missingRates.isEmpty ? "累计消费" : "累计消费 · 部分", value: total.formatted, valueColor: .primary,
                     footnote: "\(expenseCount) 笔 · 统计", stamped: false, action: onStats)
            }
            if !missingRates.isEmpty {
                Text("缺少 \(missingRates.joined(separator: "、")) 汇率，未计入")
                    .font(.caption).foregroundStyle(.orange)
                    .padding(.horizontal, Spacing.xs)
            }
        }
    }

    private func card(title: String, value: String?, valueColor: Color, footnote: String?, stamped: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.footnote).foregroundStyle(.secondary)
                if let value {
                    Text(value)
                        .font(.system(.title3, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(valueColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                if let footnote {
                    HStack(spacing: 3) {
                        Text(footnote)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(Spacing.m)
            .overlay(alignment: .topTrailing) {
                if stamped { SettledStamp(size: 36).padding(Spacing.s) }
            }
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var mine: SettlementRow? {
        settlement.rows.first { $0.participantId == myParticipantId }
    }

    private var balanceTitle: String {
        guard settlement.missingRates.isEmpty else { return "分账待补全汇率" }
        guard let mine else { return settlement.rows.isEmpty ? "分账" : "成员分账" }
        return mine.net.minor == 0 ? "你已两清" : mine.net.minor > 0 ? "你应收" : "你应付"
    }

    private var balanceValue: String? {
        guard settlement.missingRates.isEmpty, let mine else { return nil }
        return Money(minor: abs(mine.net.minor), currency: mine.net.currency).formatted
    }

    private var balanceColor: Color {
        guard let mine, mine.net.minor != 0 else { return .primary }
        return mine.net.minor > 0 ? .matcha : .accentColor
    }

    private var isSettled: Bool {
        settlement.missingRates.isEmpty && mine?.net.minor == 0 && expenseCount > 0
    }

    private var pendingText: String? {
        let count = settlement.transfers.filter { $0.from == myParticipantId || $0.to == myParticipantId }.count
        if settlement.rows.isEmpty { return "记一笔后自动计算" }
        return count > 0 ? "\(count) 笔待结清" : myParticipantId == nil ? "查看分账" : nil
    }
}

struct FilterResultView: View {
    var summary: ActivityFilter.Summary
    var onClear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("\(Text("\(summary.count) 笔").fontWeight(.semibold)) · \(summary.approximate ? "约 " : "")\(summary.total.formatted)")
                    .font(.subheadline).monospacedDigit()
                Spacer()
                Button("清除", action: onClear).font(.subheadline).frame(minHeight: 32)
            }
            if !summary.missingRates.isEmpty {
                Text("缺少 \(summary.missingRates.joined(separator: "、")) 汇率，未计入")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, Spacing.xs)
    }
}

struct BalanceCardView: View {
    var settlement: Settlement
    var myParticipantId: UUID?
    var onSettle: (PlannedTransfer) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let mine {
                Text(mine.net.minor == 0 ? "你已两清" : mine.net.minor > 0 ? "你应收" : "你应付")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(Money(minor: abs(mine.net.minor), currency: mine.net.currency).formatted)
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(mine.net.minor == 0 ? Color.primary : mine.net.minor > 0 ? Color.matcha : Color.accentColor)
            }
            if !settlement.missingRates.isEmpty {
                Label("缺少 \(settlement.missingRates.joined(separator: "、")) 汇率，未计入", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            if settlement.transfers.isEmpty {
                if !settlement.rows.isEmpty && settlement.missingRates.isEmpty {
                    HStack(spacing: Spacing.m) {
                        Image(.mascot).resizable().scaledToFit().frame(width: 72, height: 72).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            Text("大家都两清啦").font(.headline)
                            Text("没有需要转账的了").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        SettledStamp()
                    }
                }
            } else {
                Divider()
                Text("结清方式")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(settlement.transfers, id: \.self) { transfer in
                    Button { onSettle(transfer) } label: {
                        TransferRow(
                            from: settlement.name(transfer.from),
                            to: settlement.name(transfer.to),
                            amount: Money(minor: transfer.minor, currency: settlement.currency),
                            involvesMe: transfer.from == myParticipantId || transfer.to == myParticipantId
                        )
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("记录这笔还款")
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var mine: SettlementRow? {
        settlement.rows.first { $0.participantId == myParticipantId }
    }
}

private struct TransferRow: View {
    var from: String
    var to: String
    var amount: Money
    var involvesMe: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(from)
            Image(systemName: "arrow.right")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(to)
            Spacer()
            Text(amount.formatted)
                .monospacedDigit()
        }
        .font(.subheadline.weight(involvesMe ? .semibold : .regular))
        .foregroundStyle(involvesMe ? .primary : .secondary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(from) 转给 \(to) \(amount.formatted)")
    }
}

enum ExpenseDates {
    private static let zh = Locale(identifier: "zh_Hans")

    static func label(_ start: Date, _ end: Date?, timeZone: TimeZone = .current) -> String {
        guard let end else { return "\(day(start, timeZone: timeZone, weekday: true)) \(time(start, timeZone: timeZone))" }
        return "\(day(start, timeZone: timeZone)) – \(day(end, timeZone: timeZone))"
    }

    static func day(_ date: Date, timeZone: TimeZone = .current, weekday: Bool = false) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let year = parts.year == calendar.component(.year, from: .now) ? "" : "\(parts.year ?? 0)年"
        var label = "\(year)\(parts.month ?? 0)月\(parts.day ?? 0)日"
        if weekday {
            var style = Date.FormatStyle(locale: zh).weekday(.abbreviated)
            style.timeZone = timeZone
            label += " \(date.formatted(style))"
        }
        return label
    }

    static func time(_ date: Date, timeZone: TimeZone = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, locale: zh)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    static func zoneName(_ zone: TimeZone, at date: Date) -> String? {
        guard zone.secondsFromGMT(for: date) != TimeZone.current.secondsFromGMT(for: date) else { return nil }
        return zone.localizedName(for: .shortGeneric, locale: zh) ?? zone.identifier
    }
}

struct DayHeaderView: View {
    var day: DateComponents
    var rows: [ActivityRow] = []

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Text(label)
            Spacer(minLength: 0)
            Text(ActivityRow.expenseTotals(rows).map(\.formatted).joined(separator: " · "))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(.secondary)
    }

    private var label: String { Self.label(for: day) }

    static func label(for day: DateComponents) -> String {
        let calendar = Calendar.current
        let today = calendar.dateComponents([.year, .month, .day], from: .now)
        let yesterday = calendar.dateComponents([.year, .month, .day], from: calendar.date(byAdding: .day, value: -1, to: .now)!)
        if day == today { return "今天" }
        if day == yesterday { return "昨天" }
        guard let date = calendar.date(from: day) else { return "" }
        let weekday = date.formatted(Date.FormatStyle(locale: Locale(identifier: "zh_Hans")).weekday(.abbreviated))
        let year = day.year == today.year ? "" : "\(day.year ?? 0)年"
        return "\(year)\(day.month ?? 0)月\(day.day ?? 0)日 \(weekday)"
    }
}
