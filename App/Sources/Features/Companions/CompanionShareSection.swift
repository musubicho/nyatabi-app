import LedgerDomain
import SwiftUI

struct CompanionShareSection: View {
    let ledgerId: EntityID

    var body: some View {
        let locations = CompanionLocations.shared
        Section {
            Toggle(isOn: Binding(get: { locations.isSharing(ledgerId) }, set: { locations.setSharing($0, ledgerId: ledgerId) })) {
                TileRow(String(localized: "Share My Location"), symbol: "location", color: .accentColor)
            }
            .accessibilityIdentifier("companion-share-toggle")
        } header: {
            Text("Location")
        } footer: {
            Text("During the trip, companions see your last location on the map and can ask your iPhone for a fresh one. When off, they only see the cities you check in to.")
        }
        .listRowBackground(Color.cardBackground)
    }
}
