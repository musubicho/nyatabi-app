import LedgerDomain
import LedgerPersistence
import SwiftUI

struct LedgerMonthStat {
    var label: String
    var count: Int
    var average: String?
    var canGoBack: Bool
    var canGoForward: Bool
}

struct LedgerHeaderCard: View {
    var ledger: Ledger
    var plans: [Plan]
    var participants: [Participant]
    var total: Money
    var missingRates: [String]
    var expenseCount: Int
    var settlement: Settlement
    var myParticipantId: EntityID?
    var isReadOnly: Bool
    var month: LedgerMonthStat?
    var onSettlement: () -> Void
    var onStats: () -> Void
    var onMap: () -> Void
    var onWrite: () -> Void
    var onMonth: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if let caption {
                    Text(caption).font(.custom("Hiragino Mincho ProN", size: 13).weight(.heavy)).foregroundStyle(Color.accentColor)
                }
                Text(ledger.name).font(.title2.weight(.bold)).lineLimit(2).padding(.trailing, 88)
                Text("\(participants.count) 人 · 结算 \(ledger.settlementCurrency)").font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            if let cord { KnotCord(day: cord).frame(height: 24) }
            if case .upcoming = stage, let start = ledger.startsOn, let end = ledger.endsOn {
                TripProgressGrid(progress: TripProgress(plans: plans, startsOn: start, endsOn: end))
            } else {
                HStack(alignment: .top, spacing: Spacing.l) {
                    if month == nil || participants.count > 1 {
                        stat(title: balanceTitle, link: "分账", value: balanceValue, tint: balanceColor, footnote: pendingText, stamped: isSettled, action: onSettlement)
                        Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1, height: 44)
                    }
                    if let month {
                        monthStat(month)
                    } else {
                        stat(title: missingRates.isEmpty ? "累计消费" : "累计消费 · 部分", link: "统计", value: total.formatted, tint: .primary,
                             footnote: "\(expenseCount) 笔", action: onStats)
                    }
                }
                .padding(.top, Spacing.m)
                .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
                if !missingRates.isEmpty {
                    Text("缺少 \(missingRates.joined(separator: "、")) 汇率，未计入").font(.caption).foregroundStyle(.orange)
                }
            }
            HStack(spacing: Spacing.s) {
                HStack(spacing: -8) {
                    ForEach(participants.prefix(5)) { person in
                        AvatarView(name: person.name, avatar: person.avatar, size: 28)
                            .overlay(Circle().strokeBorder(Color.cardBackground, lineWidth: 2))
                    }
                }
                .accessibilityHidden(true)
                Spacer(minLength: Spacing.s)
                chip("地图", primary: false, action: onMap)
                if !isReadOnly { chip("记一笔", primary: true, action: onWrite) }
            }
        }
        .padding(18)
        .overlay(alignment: .topTrailing) {
            Image("cover-" + LedgerCovers.cover(type: ledger.type, name: ledger.name))
                .resizable().scaledToFit()
                .frame(width: 72, height: 72)
                .padding(14)
                .accessibilityHidden(true)
        }
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var stage: TripStage? { TripStage(ledger: ledger, now: .now) }

    private var dayCount: Int {
        (ledger.startsOn.flatMap { start in ledger.endsOn.flatMap { LocalClock.days(from: start, to: $0) } } ?? 0) + 1
    }

    private var cord: TripDay? {
        switch stage {
        case .inProgress(let day, let count): TripDay(index: day, count: count)
        case .finished: TripDay(index: dayCount + 1, count: dayCount)
        case .upcoming, nil: nil
        }
    }

    private var caption: String? {
        guard let stage, let start = ledger.startsOn, let end = ledger.endsOn else { return nil }
        switch stage {
        case .upcoming(let days): return days == 1 ? "明天出发" : "出发前 · 还有 \(days) 天"
        case .inProgress(let day, let count): return "第\(KanjiNumber.string(day))日 · 全\(KanjiNumber.string(count))日"
        case .finished:
            return "\(Self.kanjiDay(start, withMonth: true)) – \(Self.kanjiDay(end, withMonth: start.prefix(7) != end.prefix(7))) · 全\(KanjiNumber.string(dayCount))日"
        }
    }

    private static func kanjiDay(_ day: String, withMonth: Bool) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return day }
        return (withMonth ? "\(KanjiNumber.string(parts[1]))月" : "") + "\(KanjiNumber.string(parts[2]))日"
    }

    private func monthStat(_ month: LedgerMonthStat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 0) {
                monthStep("chevron.left", "上个月", id: "month-previous", enabled: month.canGoBack, by: -1)
                Text(month.label).foregroundStyle(Color(uiColor: .label)).accessibilityIdentifier("ledger-month")
                monthStep("chevron.right", "下个月", id: "month-next", enabled: month.canGoForward, by: 1)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(Color(uiColor: .secondaryLabel))
            .padding(.leading, -8)
            .frame(height: 16)
            Button(action: onStats) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(total.formatted).font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text("\(month.count) 笔" + (month.average.map { " · 日均 \($0)" } ?? "")).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ledger-month-total")
        }
    }

    private func monthStep(_ symbol: String, _ label: String, id: String, enabled: Bool, by delta: Int) -> some View {
        Button { onMonth(delta) } label: {
            Image(systemName: symbol).frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func stat(title: String, link: String, value: String?, tint: Color, footnote: String?, stamped: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 3) {
                    Text(title)
                    Spacer(minLength: 0)
                    Text(link)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                }
                .font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                if let value {
                    HStack(spacing: Spacing.s) {
                        Text(value).font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
                        if stamped { SettledStamp(size: 26) }
                    }
                }
                if let footnote { Text(footnote).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel)) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func chip(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(primary ? Color.pageBackground : Color(uiColor: .label))
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(primary ? Color.accentColor : Color.primary.opacity(0.06), in: Capsule())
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

    var navigationSubtitle: String? {
        guard let value = balanceValue, mine?.net.minor != 0 else { return nil }
        return "\(balanceTitle) \(value)"
    }
}
