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
                        Label(TravelModeStyle.name(option), menuMusubi: option == mode ? "checkmark" : TravelModeStyle.symbol(option))
                        Text(TravelModeStyle.duration(seconds))
                    }
                } else if estimate?.noRoute.contains(option) == true {
                    Button {} label: { Label(TravelModeStyle.name(option), menuMusubi: TravelModeStyle.symbol(option)); Text("No route") }.disabled(true)
                }
            }
            if let directions = leg.directions(mode) {
                Section("Navigate This Leg") {
                    ForEach(MapsApp.installed, id: \.self) { app in
                        Button(app.name) { app.open(directions) }
                    }
                }
            }
            if let estimate {
                Text("Updated \(estimate.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                if !estimate.isFresh() { Text("Previous estimate — refresh when online") }
            }
            if let instant = leg.to.instant, instant <= .now { Text("General estimate, not historical travel time") }
            Button { model.refresh(leg.from.date) } label: { Label("Refresh Estimates", menuMusubi: "arrow.clockwise") }
        } label: {
            HStack(spacing: compact ? 3 : 6) {
                Group {
                    if let mode, let seconds = estimate?.times[mode] {
                        if compact { Label("About \(TravelModeStyle.duration(seconds))", musubi: TravelModeStyle.symbol(mode), size: 12, monochrome: true) }
                        else { Label("\(TravelModeStyle.name(mode)) · about \(TravelModeStyle.duration(seconds))", musubi: TravelModeStyle.symbol(mode), size: 14, monochrome: true) }
                    } else if model.loadingDates.contains(leg.from.date) {
                        Label("Estimating…", musubi: "clock", size: compact ? 12 : 14, monochrome: true)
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

extension JourneyMapDay.Leg {
    func directions(_ mode: TravelMode?) -> MapsDirections? {
        guard let start = from.place, let end = to.place else { return nil }
        return MapsDirections(origin: start, destination: end, mode: mode)
    }
}
