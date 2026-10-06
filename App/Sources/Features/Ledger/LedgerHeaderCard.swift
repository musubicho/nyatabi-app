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
    private var companions: [Participant] { participants.filter { !$0.isGuest } }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if let caption {
                    Text(caption).font(.custom("Hiragino Mincho ProN", size: 13).weight(.heavy)).foregroundStyle(Color.accentColor)
                }
                Text(ledger.name).font(.title2.weight(.bold)).lineLimit(2).padding(.trailing, 88)
                Text(verbatim: "\(ledger.isTrip ? String(localized: "\(companions.count) companions") : String(localized: "\(companions.count) people")) · \(String(localized: "Settle in \(ledger.settlementCurrency)"))").font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            if let cord { KnotCord(day: cord).frame(height: 24) }
            if case .upcoming = stage, let start = ledger.startsOn, let end = ledger.endsOn {
                TripProgressGrid(progress: TripProgress(plans: plans, startsOn: start, endsOn: end))
            } else {
                HStack(alignment: .top, spacing: Spacing.l) {
                    if month == nil || participants.count > 1 {
                        stat(title: balanceTitle, link: String(localized: "Balances"), value: balanceValue, tint: balanceColor, footnote: pendingText, stamped: isSettled, action: onSettlement)
                        Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1, height: 44)
                    }
                    if let month {
                        monthStat(month)
                    } else {
                        stat(title: missingRates.isEmpty ? String(localized: "Total spent") : String(localized: "Total spent · partial"), link: String(localized: "Stats"), value: total.formatted, tint: .primary,
                             footnote: String(localized: "\(expenseCount) expenses"), action: onStats)
                    }
                }
                .padding(.top, Spacing.m)
                .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
                if !missingRates.isEmpty {
                    Text(CurrencyPresets.missingRatesNotice(missingRates)).font(.caption).foregroundStyle(.orange)
                }
            }
            HStack(spacing: Spacing.s) {
                HStack(spacing: -8) {
                    ForEach(companions.prefix(5)) { person in
                        AvatarView(name: person.name, avatar: person.avatar, size: 28)
                            .overlay(Circle().strokeBorder(Color.cardBackground, lineWidth: 2))
                    }
                }
                .accessibilityHidden(true)
                Spacer(minLength: Spacing.s)
                chip(String(localized: "Map"), primary: false, action: onMap)
                if !isReadOnly { chip(String(localized: "Add Expense"), primary: true, action: onWrite) }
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
        case .upcoming(let days): return days == 1 ? String(localized: "Leaving tomorrow") : String(localized: "Before the trip · \(days) days to go")
        case .inProgress(let day, let count): return "\(TripDayText.day(day)) · \(TripDayText.length(count))"
        case .finished:
            let dates = TripDayText.usesKanji ? "\(KanjiNumber.day(start, withMonth: true)) – \(KanjiNumber.day(end, withMonth: start.prefix(7) != end.prefix(7)))" : DayFormat.range(start, end) ?? ""
            return "\(dates) · \(TripDayText.length(dayCount))"
        }
    }

    private func monthStat(_ month: LedgerMonthStat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 0) {
                monthStep("chevron.left", String(localized: "Previous Month"), id: "month-previous", enabled: month.canGoBack, by: -1)
                Text(month.label).foregroundStyle(Color(uiColor: .label)).accessibilityIdentifier("ledger-month")
                monthStep("chevron.right", String(localized: "Next Month"), id: "month-next", enabled: month.canGoForward, by: 1)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(Color(uiColor: .secondaryLabel))
            .padding(.leading, -8)
            .frame(height: 16)
            Button(action: onStats) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(total.formatted).font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(verbatim: [String(localized: "\(month.count) expenses"), month.average.map { String(localized: "\($0) daily average") }].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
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

    @ViewBuilder
    private func chip(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        let button = Button(title, action: action).buttonBorderShape(.capsule).font(.subheadline.weight(.semibold))
        if primary { button.buttonStyle(.glassProminent) } else { button.buttonStyle(.glass).tint(.primary) }
    }

    private var mine: SettlementRow? {
        settlement.rows.first { $0.participantId == myParticipantId }
    }

    private var balanceTitle: String {
        guard settlement.missingRates.isEmpty else { return String(localized: "Balances need exchange rates") }
        guard let mine else { return settlement.rows.isEmpty ? String(localized: "Balances") : String(localized: "Member balances") }
        return mine.net.minor == 0 ? String(localized: "You're settled up") : mine.net.minor > 0 ? String(localized: "You're owed") : String(localized: "You owe")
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
        if settlement.rows.isEmpty { return String(localized: "Calculated after the first expense") }
        return count > 0 ? String(localized: "\(count) to settle") : myParticipantId == nil ? String(localized: "View balances") : nil
    }

    var navigationSubtitle: String? {
        guard let value = balanceValue, mine?.net.minor != 0 else { return nil }
        return "\(balanceTitle) \(value)"
    }
}
