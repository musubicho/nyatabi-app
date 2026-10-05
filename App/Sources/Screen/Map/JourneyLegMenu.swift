import LedgerDomain
import SwiftUI

struct JourneyLegMenu: View {
    var model: JourneyMapModel
    var leg: JourneyMapDay.Leg
    var compact = false

    var body: some View {
        let estimate = model.estimate(leg)
        let mode = model.mode(leg)
        Menu {
            ForEach([TravelMode.walk, .transit, .car], id: \.self) { option in
                if let seconds = estimate?.times[option] {
                    Button { model.choose(option, for: leg) } label: {
                        Label(TravelModeStyle.name(option), musubi: option == mode ? "checkmark" : TravelModeStyle.symbol(option))
                        Text(TravelModeStyle.duration(seconds))
                    }
                } else if estimate?.noRoute.contains(option) == true {
                    Button {} label: { Label(TravelModeStyle.name(option), musubi: TravelModeStyle.symbol(option)); Text("No route") }.disabled(true)
                }
            }
            if let estimate {
                Text("Updated \(estimate.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                if !estimate.isFresh() { Text("Previous estimate — refresh when online") }
            }
            if let instant = leg.to.instant, instant <= .now { Text("General estimate, not historical travel time") }
            Button { model.refresh(leg.from.date) } label: { Label("Refresh Estimates", musubi: "arrow.clockwise") }
        } label: {
            HStack(spacing: compact ? 3 : 6) {
                Group {
                    if let mode, let seconds = estimate?.times[mode] {
                        if compact { Label("About \(TravelModeStyle.duration(seconds))", systemImage: TravelModeStyle.symbol(mode)) }
                        else { Label("\(TravelModeStyle.name(mode)) · about \(TravelModeStyle.duration(seconds))", systemImage: TravelModeStyle.symbol(mode)) }
                    } else if model.loadingDates.contains(leg.from.date) {
                        Label("Estimating…", systemImage: "clock")
                    } else {
                        Label("Estimate unavailable", systemImage: "questionmark.circle")
                    }
                }
                if !compact { Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)) }
            }
            .font(compact ? .caption2.weight(.semibold) : .footnote)
            .foregroundStyle(compact ? .primary : .secondary)
            .padding(.horizontal, compact ? Spacing.s : 0).padding(.vertical, compact ? 5 : Spacing.s)
            .background { if compact { Capsule().fill(Color.cardBackground).shadow(color: .black.opacity(0.12), radius: 2) } }
        }
        .tint(.primary)
        .accessibilityIdentifier("journey-leg-\(leg.id)")
    }
}
