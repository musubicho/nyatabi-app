import LedgerDomain
import SwiftUI

extension LedgerHeaderCard {
    @ViewBuilder
    func viewSection(_ view: TripView, trip: TripHero, stage: TripStage) -> some View {
        switch (view, stage) {
        case (.ledger, _):
            ledgerSection(trip, stage: stage)
        case (.travel, .inProgress(let day, let count)):
            travelSection(trip, day: TripDay(index: day, count: count))
        default:
            tripSection(trip, stage: stage)
        }
    }

    private func travelSection(_ trip: TripHero, day: TripDay) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if let caption { TripDayLine(caption: caption, day: day).padding(.trailing, 80) }
            if let next = trip.next {
                upNext(next, caption: String(localized: "Up next · \(next.startTime ?? "")"))
            } else if let later = trip.later {
                upNext(later.plan, caption: [later.day, later.plan.startTime].compactMap { $0 }.joined(separator: " · "))
            } else {
                Text("No plans today").font(.subheadline).foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            CompanionStrip(ledgerId: ledger.id, onOpen: onCompanions)
            HStack(alignment: .top, spacing: Spacing.l) {
                link(String(localized: "Today"), value: trip.focus.formatted, tint: Color(uiColor: .label), action: onStats)
                link(String(localized: "Whole trip"), value: total.formatted, tint: Color(uiColor: .label), action: onStats)
                if participants.count > 1 {
                    link(balanceTitle, value: balanceValue, tint: balanceColor, action: onSettlement)
                        .accessibilityIdentifier("ledger-balance")
                }
            }
            .modifier(HeroDivider())
        }
    }

    private func upNext(_ plan: Plan, caption: String) -> some View {
        Button { onPlan(plan) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 3) {
                    Text(verbatim: caption)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                }
                .font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                HStack(spacing: Spacing.s) {
                    PlanTile(kind: plan.kind)
                    Text(plan.title).font(.system(size: 28, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 80)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func ledgerSection(_ trip: TripHero, stage: TripStage) -> some View {
        let shared = participants.count > 1
        let people = Int64(max(1, companions.count))
        return VStack(alignment: .leading, spacing: Spacing.m) {
            if let caption, !showsName {
                Text(caption).font(.custom("Hiragino Mincho ProN", size: 13).weight(.heavy)).foregroundStyle(Color.accentColor)
            }
            Button(action: shared ? onSettlement : onStats) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        Text(verbatim: shared ? balanceTitle : String(localized: "Whole trip"))
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                    }
                    .font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                    Text(verbatim: shared ? balanceValue ?? total.formatted : total.formatted)
                        .font(.system(size: 38, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(shared ? balanceColor : .primary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 80)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ledger-balance")
            .overlay(alignment: .bottomTrailing) {
                if shared, isSettled { SettledStamp(size: 52).padding(.trailing, Spacing.s) }
            }
            if shared, !isSettled, !isReadOnly, balanceValue != nil {
                Button("Settle Up", action: onSettlement)
                    .buttonStyle(.capsule(.primary)).controlSize(.small)
            }
            if !trip.tripShares.isEmpty { ShareStrip(shares: trip.tripShares) }
            HStack(alignment: .top, spacing: Spacing.l) {
                if case .inProgress = stage {
                    link(String(localized: "Today"), value: trip.focus.formatted, tint: Color(uiColor: .label), action: onStats)
                }
                if shared {
                    link(String(localized: "Whole trip"), value: total.formatted, tint: Color(uiColor: .label), action: onStats)
                }
                link(String(localized: "Per person"), value: Money(minor: total.minor / people, currency: total.currency).formatted, tint: Color(uiColor: .label), action: onStats)
            }
            .modifier(HeroDivider())
        }
    }
}

struct HeroDivider: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.top, Spacing.m)
            .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
    }
}
