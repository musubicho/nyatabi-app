import LedgerDomain
import LedgerPersistence
import SwiftUI

struct LedgerHeaderCard: View {
    var ledger: Ledger
    var participants: [Participant]
    var total: Money
    var missingRates: [String]
    var expenseCount: Int
    var settlement: Settlement
    var myParticipantId: EntityID?
    var isReadOnly: Bool
    var onSettlement: () -> Void
    var onStats: () -> Void
    var onMap: () -> Void
    var onWrite: () -> Void

    static let overhang: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if let caption {
                    Text(caption).font(.custom("Hiragino Mincho ProN", size: 13).weight(.heavy)).foregroundStyle(Color.accentColor)
                }
                Text(ledger.name).font(.title2.weight(.bold)).lineLimit(2).padding(.trailing, 88)
                Text("\(participants.count) 人 · 结算 \(ledger.settlementCurrency)").font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            if let progress { KnotCord(day: progress).frame(height: 24) }
            HStack(alignment: .top, spacing: Spacing.l) {
                stat(title: balanceTitle, link: "分账", value: balanceValue, tint: balanceColor, footnote: pendingText, action: onSettlement)
                Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1, height: 44)
                stat(title: missingRates.isEmpty ? "累计消费" : "累计消费 · 部分", link: "统计", value: total.formatted, tint: .primary,
                     footnote: "\(expenseCount) 笔", action: onStats)
            }
            .padding(.top, Spacing.m)
            .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
            if !missingRates.isEmpty {
                Text("缺少 \(missingRates.joined(separator: "、")) 汇率，未计入").font(.caption).foregroundStyle(.orange)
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
            if isSettled { SettledStamp(size: 40).padding(.top, 58).padding(.trailing, 18) }
        }
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.top, Self.overhang)
        .overlay(alignment: .topTrailing) {
            Image("cover-" + LedgerCovers.cover(type: ledger.type, name: ledger.name))
                .resizable().scaledToFit()
                .frame(width: 88, height: 88)
                .padding(.trailing, 12)
                .shadow(color: .black.opacity(0.12), radius: 8, y: 6)
                .accessibilityHidden(true)
        }
    }

    private var progress: TripDay? { TripDay.progress(startsOn: ledger.startsOn, endsOn: ledger.endsOn, on: Date()) }

    private var caption: String? {
        guard let progress, let start = ledger.startsOn, let end = ledger.endsOn else { return nil }
        let total = "全\(LedgerHeroView.kanji(progress.count))日"
        if (1...progress.count).contains(progress.index) { return "第\(LedgerHeroView.kanji(progress.index))日 · \(total)" }
        return "\(Self.kanjiDay(start, withMonth: true)) – \(Self.kanjiDay(end, withMonth: start.prefix(7) != end.prefix(7))) · \(total)"
    }

    private static func kanjiDay(_ day: String, withMonth: Bool) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return day }
        return (withMonth ? "\(LedgerHeroView.kanji(parts[1]))月" : "") + "\(LedgerHeroView.kanji(parts[2]))日"
    }

    private func stat(title: String, link: String, value: String?, tint: Color, footnote: String?, action: @escaping () -> Void) -> some View {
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
                    Text(value).font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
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
