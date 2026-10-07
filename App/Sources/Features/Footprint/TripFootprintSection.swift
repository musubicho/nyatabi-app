import LedgerDomain
import SwiftUI

struct TripFootprintSection: View {
    let ledgerId: EntityID
    @State private var recorder = FootprintRecorder.shared

    var body: some View {
        let global = recorder.settings.global
        let chosen = recorder.settings.trips[ledgerId]
        Section {
            Menu {
                Picker(selection: Binding(get: { chosen }, set: { recorder.settings.trips[ledgerId] = $0 })) {
                    Text("Follow Settings (\(global.title))").tag(TrackPrecision?.none)
                    ForEach(TrackPrecision.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                } label: {}
            } label: {
                TileRow(String(localized: "Track Detail"), symbol: "point.bottomleft.forward.to.point.topright.scurvepath", color: .kin) {
                    HStack(spacing: Spacing.xs) {
                        Text(chosen?.title ?? String(localized: "Follow Settings"))
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                    }
                }
                .foregroundStyle(Color(uiColor: .label))
            }
            .accessibilityIdentifier("trip-footprint-precision")
        } header: {
            Text("Footprint")
        } footer: {
            Text("Today's choice in the map menu comes first, then this trip, then Settings › Footprint. Only affects this iPhone.")
        }
        .listRowBackground(Color.cardBackground)
    }
}
