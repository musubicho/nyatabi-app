import LedgerDomain
import LedgerPersistence
import SwiftUI

struct LedgerHeaderCard: View {
    var ledger: Ledger
    var plans: [Plan]
    var participants: [Participant]
    var total: Money
    var myShare: Money?
    var missingRates: [String]
    var expenseCount: Int
    var settlement: Settlement
    var myParticipantId: EntityID?
    var isReadOnly: Bool
    var daily: DailyHero?
    var trip: TripHero?
    var onSettlement: () -> Void
    var onStats: () -> Void
    var onYearStats: () -> Void = {}
    var onAllStats: () -> Void = {}
    var onMap: () -> Void
    var onCompanions: () -> Void = {}
    var trail: TrailTrip?
    var onTrail: (TrailAction) -> Void = { _ in }
    var onWrite: () -> Void
    var onMonth: (Int) -> Void
    var onPickMonth: () -> Void
    var onDay: (Int) -> Void
    var onPlan: (Plan) -> Void
    var monthSwipe: MonthSwipe
    var view: TripView?
    var companions: [Participant] { participants.filter { !$0.isGuest } }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if showsName { nameBlock }
            if let daily {
                DailyHeroPager(hero: daily, swipe: monthSwipe, onPickMonth: onPickMonth, onStats: onStats, onYearStats: onYearStats, onAllStats: onAllStats, onMonth: onMonth, onDay: onDay)
                if participants.count > 1 { balancePill }
            } else if let trip, let stage {
                if let view { viewSection(view, trip: trip, stage: stage) } else { tripSection(trip, stage: stage) }
            }
            if ledger.isTrip, !isReadOnly { FootprintStrip(ledger: ledger, stage: stage, sharingOnly: view != nil) }
            if let trail, stage == .finished {
                TrailProLive {
                    TripTrailCard(trip: trail, embedded: true, onReplay: { onTrail(.replay) }, onDays: { onTrail(.days) }, onShare: { onTrail(.share) })
                }
            }
            if !missingRates.isEmpty {
                Text(CurrencyPresets.missingRatesNotice(missingRates)).font(.caption).foregroundStyle(.orange)
            }
            chipRow
        }
        .padding(18)
        .overlay(alignment: .topTrailing) {
            if ledger.isTrip {
                Image("cover-" + LedgerCovers.cover(type: ledger.type, name: ledger.name))
                    .resizable().scaledToFit()
                    .frame(width: showsName ? 72 : 64, height: showsName ? 72 : 64)
                    .padding(14)
                    .accessibilityHidden(true)
            }
        }
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var chipRow: some View {
        HStack(spacing: Spacing.s) {
            if view == nil {
                HStack(spacing: -8) {
                    ForEach(companions.prefix(5)) { person in
                        AvatarView(name: person.name, avatar: person.avatar, size: 28)
                            .overlay(Circle().strokeBorder(Color.cardBackground, lineWidth: 2))
                    }
                }
                .accessibilityHidden(true)
            }
            Spacer(minLength: Spacing.s)
            chip(String(localized: "Map"), primary: false, action: onMap)
            if !isReadOnly { chip(String(localized: "Add Expense"), primary: true, action: onWrite) }
        }
    }

    var showsName: Bool {
        guard ledger.isTrip else { return false }
        if case .upcoming = stage { return true }
        return stage == nil
    }

    var infoLine: String {
        "\(ledger.isTrip ? String(localized: "\(companions.count) companions") : String(localized: "\(companions.count) people")) · \(String(localized: "Settle in \(ledger.settlementCurrency)"))"
    }

    private var nameBlock: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let caption {
                Text(caption).font(.custom("Hiragino Mincho ProN", size: 13).weight(.heavy)).foregroundStyle(Color.accentColor)
            }
            Text(ledger.name).font(.title2.weight(.bold)).lineLimit(2).padding(.trailing, 88)
            Text(verbatim: infoLine).font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
        }
    }

    var balancePill: some View {
        Button(action: onSettlement) {
            HStack(spacing: Spacing.s) {
                HStack(spacing: Spacing.s) {
                    Text(balanceTitle)
                    if let balanceValue {
                        Text(balanceValue).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit().foregroundStyle(balanceColor)
                    }
                    if isSettled { SettledStamp(size: 22) }
                    if let pendingText { Text(verbatim: "· \(pendingText)").foregroundStyle(Color(uiColor: .secondaryLabel)) }
                }
                .font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
            }
            .padding(.horizontal, Spacing.m).padding(.vertical, 10)
            .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ledger-balance")
    }

    @ViewBuilder
    private func chip(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        let button = Button(title, action: action).buttonBorderShape(.capsule).font(.subheadline.weight(.semibold))
        if primary { button.buttonStyle(.glassProminent) } else { button.buttonStyle(.glass).tint(.primary) }
    }

    var stage: TripStage? { TripStage(ledger: ledger, now: .now) }

    var dayCount: Int {
        (ledger.startsOn.flatMap { start in ledger.endsOn.flatMap { LocalClock.days(from: start, to: $0) } } ?? 0) + 1
    }

    var caption: String? {
        guard let stage, let start = ledger.startsOn, let end = ledger.endsOn else { return nil }
        switch stage {
        case .upcoming(let days): return days == 1 ? String(localized: "Leaving tomorrow") : String(localized: "Before the trip · \(days) days to go")
        case .inProgress(let day, let count): return "\(TripDayText.day(day)) · \(TripDayText.length(count))"
        case .finished:
            let dates = TripDayText.usesKanji ? "\(KanjiNumber.day(start, withMonth: true)) – \(KanjiNumber.day(end, withMonth: start.prefix(7) != end.prefix(7)))" : DayFormat.range(start, end) ?? ""
            return "\(dates) · \(TripDayText.length(dayCount))"
        }
    }

    private var mine: SettlementRow? {
        settlement.rows.first { $0.participantId == myParticipantId }
    }

    var balanceTitle: String {
        guard settlement.missingRates.isEmpty else { return String(localized: "Balances need exchange rates") }
        guard let mine else { return settlement.rows.isEmpty ? String(localized: "Balances") : String(localized: "Member balances") }
        return mine.net.minor == 0 ? String(localized: "You're settled up") : mine.net.minor > 0 ? String(localized: "You're owed") : String(localized: "You owe")
    }

    var balanceValue: String? {
        guard settlement.missingRates.isEmpty, let mine, mine.net.minor != 0 else { return nil }
        return Money(minor: abs(mine.net.minor), currency: mine.net.currency).formatted
    }

    var balanceColor: Color {
        guard let mine, mine.net.minor != 0 else { return .primary }
        return mine.net.minor > 0 ? .matcha : .accentColor
    }

    var isSettled: Bool {
        settlement.missingRates.isEmpty && mine?.net.minor == 0 && expenseCount > 0
    }

    var pendingText: String? {
        let count = settlement.transfers.filter { $0.from == myParticipantId || $0.to == myParticipantId }.count
        if settlement.rows.isEmpty { return String(localized: "Calculated after the first expense") }
        return count > 0 ? String(localized: "\(count) to settle") : myParticipantId == nil ? String(localized: "View balances") : nil
    }

    var navigationSubtitle: String? {
        guard let value = balanceValue else { return nil }
        return "\(balanceTitle) \(value)"
    }
}
