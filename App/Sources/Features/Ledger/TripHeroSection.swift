import LedgerDomain
import SwiftUI

extension LedgerHeaderCard {
    @ViewBuilder
    func tripSection(_ trip: TripHero, stage: TripStage) -> some View {
        switch stage {
        case .upcoming:
            if let start = ledger.startsOn, let end = ledger.endsOn {
                TripProgressGrid(progress: TripProgress(plans: plans, startsOn: start, endsOn: end))
            }
            if trip.prepaid.minor > 0 || participants.count > 1 {
                footer(leading: trip.prepaid.minor > 0 ? (String(localized: "Prepaid"), trip.prepaid.formatted) : nil)
            }
        case .inProgress(let day, let count):
            focus(trip, title: String(localized: "Spent today"))
            if !trip.shares.isEmpty { ShareStrip(shares: trip.shares) }
            if let next = trip.next { nextStop(next) }
            CompanionStrip(ledgerId: ledger.id, onOpen: onCompanions)
            KnotCord(day: TripDay(index: day, count: count)).frame(height: 20)
            footer(leading: (String(localized: "Whole trip"), total.formatted))
        case .finished:
            focus(trip, title: String(localized: "This trip"))
            if !trip.shares.isEmpty { ShareStrip(shares: trip.shares) }
            if participants.count > 1 { settleRow }
            KnotCord(day: TripDay(index: dayCount + 1, count: dayCount)).frame(height: 20)
        }
    }

    private func focus(_ trip: TripHero, title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let caption {
                Text(caption).font(.custom("Hiragino Mincho ProN", size: 13).weight(.heavy)).foregroundStyle(Color.accentColor)
                    .padding(.bottom, 6)
            }
            Button(action: onStats) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        Text(title)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                    }
                    .font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                    Text(trip.focus.formatted).font(.system(size: 38, weight: .semibold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(verbatim: [String(localized: "\(trip.count) expenses"), trip.detail].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("trip-hero-focus")
        }
        .padding(.trailing, 80)
    }

    private func nextStop(_ plan: Plan) -> some View {
        Button { onPlan(plan) } label: {
            HStack(spacing: Spacing.m) {
                PlanTile(kind: plan.kind)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Up next · \(plan.startTime ?? "")").font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                    Text(plan.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
            }
            .padding(.horizontal, Spacing.m).padding(.vertical, 10)
            .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var settleRow: some View {
        HStack(spacing: Spacing.m) {
            Button(action: onSettlement) {
                VStack(alignment: .leading, spacing: 1) {
                    if let pendingText { Text(verbatim: pendingText).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel)) }
                    HStack(spacing: 6) {
                        Text(verbatim: balanceTitle).font(.subheadline)
                        if let balanceValue {
                            Text(verbatim: balanceValue).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit().foregroundStyle(balanceColor)
                        }
                        if isSettled { SettledStamp(size: 22) }
                    }
                    .lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ledger-balance")
            if !isSettled, !isReadOnly, balanceValue != nil {
                Button("Settle Up", action: onSettlement)
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small)
            }
        }
        .padding(.horizontal, Spacing.m).padding(.vertical, 10)
        .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func footer(leading: (String, String)?) -> some View {
        HStack(alignment: .top, spacing: Spacing.l) {
            if let leading { link(leading.0, value: leading.1, tint: Color(uiColor: .label), action: onStats) }
            if participants.count > 1 {
                link(balanceTitle, value: balanceValue, tint: balanceColor, action: onSettlement)
                    .accessibilityIdentifier("ledger-balance")
            }
        }
        .padding(.top, Spacing.m)
        .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
    }

    private func link(_ title: String, value: String?, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 3) {
                    Text(verbatim: title)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                }
                .font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                if let value {
                    Text(verbatim: value).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit().foregroundStyle(tint)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}
