import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ExpenseRowView: View {
    var row: ActivityRow

    var onOpenPlace: (UUID) -> Void = { _ in }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: row.kind == .transfer ? "arrow.left.arrow.right" : CategoryStyle.symbol(for: row.category))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color(uiColor: CategoryStyle.color(for: row.category)))
                .frame(width: 34, height: 34)
                .background(Color(uiColor: CategoryStyle.color(for: row.category)).opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.merchant).font(.body.weight(.medium)).lineLimit(2)
                    Spacer(minLength: 4)
                    Text(row.total.formatted).font(.body.weight(.semibold)).monospacedDigit().fixedSize(horizontal: true, vertical: false)
                }
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                if let placeId = row.placeId {
                    Button { onOpenPlace(placeId) } label: {
                        Label(placeLabel, systemImage: "mappin.and.ellipse")
                            .font(.caption).lineLimit(1)
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityHint("在地图中查看")
                }
            }
        }
        .padding(.vertical, 4)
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
            var style = Date.FormatStyle(date: .omitted, time: .shortened)
            style.timeZone = TimeZone(identifier: row.timeZone) ?? .current
            return "\(base) · \(row.occurredAt.formatted(style))"
        }
        return "\(base) · \(ExpenseDates.label(row.occurredAt, endsAt, timeZone: TimeZone(identifier: row.timeZone) ?? .current))"
    }
}

struct LedgerOverviewView: View {
    var total: Money
    var missingRates: [String]
    var settlement: Settlement
    var myParticipantId: UUID?
    var onSettlement: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("累计消费 · \(total.currency)\(missingRates.isEmpty ? "" : " · 部分金额")")
                .font(.subheadline).foregroundStyle(.secondary)
            Text(total.formatted).font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
            Button(action: onSettlement) {
                HStack {
                    Text(status).foregroundStyle(.primary)
                    Spacer()
                    Text("查看分账")
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .font(.subheadline)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            if !missingRates.isEmpty {
                Text("缺少 \(missingRates.joined(separator: "、")) 汇率，未计入")
                    .font(.caption).foregroundStyle(.orange)
            }
        }.padding(.vertical, 8)
    }

    private var status: String {
        guard settlement.missingRates.isEmpty else { return "分账待补全汇率" }
        guard let mine = settlement.rows.first(where: { $0.participantId == myParticipantId }) else { return "成员分账" }
        if mine.net.minor == 0 { return "你已两清" }
        return "\(mine.net.minor > 0 ? "你应收" : "你应付") \(Money(minor: abs(mine.net.minor), currency: mine.net.currency).formatted)"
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
                    .font(.largeTitle.weight(.bold))
                    .monospacedDigit()
            }
            if !settlement.missingRates.isEmpty {
                Label("缺少 \(settlement.missingRates.joined(separator: "、")) 汇率，未计入", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            if settlement.transfers.isEmpty {
                if !settlement.rows.isEmpty && settlement.missingRates.isEmpty {
                    Label("已结清", systemImage: "checkmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(.green)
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
    static func label(_ start: Date, _ end: Date?, timeZone: TimeZone = .current) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: end == nil ? .shortened : .omitted)
        style.timeZone = timeZone
        guard let end else { return start.formatted(style) }
        var short = Date.FormatStyle().month(.abbreviated).day()
        short.timeZone = timeZone
        return "\(start.formatted(short)) – \(end.formatted(style))"
    }
}

struct DayHeaderView: View {
    var day: DateComponents
    var rows: [ActivityRow] = []

    var body: some View {
        HStack(alignment: .top) {
            Text(label)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                ForEach(ActivityRow.expenseTotals(rows), id: \.currency) { amount in
                    Text(amount.formatted)
                        .monospacedDigit()
                }
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.vertical, 4)
    }

    private var label: String {
        let calendar = Calendar.current
        let today = calendar.dateComponents([.year, .month, .day], from: .now)
        let yesterday = calendar.dateComponents([.year, .month, .day], from: calendar.date(byAdding: .day, value: -1, to: .now)!)
        if day == today { return "今天" }
        if day == yesterday { return "昨天" }
        return calendar.date(from: day)?.formatted(date: .abbreviated, time: .omitted) ?? ""
    }
}
