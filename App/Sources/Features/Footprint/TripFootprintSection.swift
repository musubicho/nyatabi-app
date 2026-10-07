import LedgerDomain
import SwiftUI

struct TripFootprintSection: View {
    let ledgerId: EntityID
    @State private var recorder = FootprintRecorder.shared

    var body: some View {
        let global = recorder.settings.global
        Section {
            Picker(selection: Binding(get: { recorder.settings.trips[ledgerId] }, set: { recorder.settings.trips[ledgerId] = $0 })) {
                Text("Follow Settings (\(global.title))").tag(TrackPrecision?.none)
                ForEach(TrackPrecision.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            } label: {
                TileRow(String(localized: "Track Detail for This Trip"), symbol: "point.bottomleft.forward.to.point.topright.scurvepath", color: .kin)
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("trip-footprint-precision")
        } header: {
            Text("Footprint")
        } footer: {
            Text("Today's choice in the map menu comes first, then this trip, then Settings › Footprint. Only affects this iPhone.")
        }
        .listRowBackground(Color.cardBackground)
    }
}
