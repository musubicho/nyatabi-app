import LedgerDomain
import MapKit
import SwiftUI

struct PlaceResultsSheet: View {
    var initialHint: PlaceHint
    var initialCoordinate: CLLocationCoordinate2D?
    var initialRegion: MKCoordinateRegion? = nil
    var ledgerId: EntityID? = nil
    var startRegion: (() async -> MKCoordinateRegion?)? = nil
    var search: (PlaceHint) async -> [Candidate]
    var onSelect: (Candidate) -> Void

    var body: some View {
        PlaceChooserRepresentable(initialHint: initialHint, initialCoordinate: initialCoordinate, initialRegion: initialRegion, ledgerId: ledgerId,
                                  startRegion: startRegion, search: search, onSelect: onSelect)
            .ignoresSafeArea()
    }
}

private struct PlaceChooserRepresentable: UIViewControllerRepresentable {
    var initialHint: PlaceHint
    var initialCoordinate: CLLocationCoordinate2D?
    var initialRegion: MKCoordinateRegion?
    var ledgerId: EntityID?
    var startRegion: (() async -> MKCoordinateRegion?)?
    var search: (PlaceHint) async -> [Candidate]
    var onSelect: (Candidate) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> PlaceChooserViewController {
        let query = initialHint.address?.isEmpty == false ? initialHint.address! :
            [initialHint.name, initialHint.branch, initialHint.area].compactMap { $0 }.joined(separator: " ")
        return PlaceChooserViewController(query: query, coordinate: initialCoordinate, region: initialRegion, ledgerId: ledgerId, startRegion: startRegion,
                                          search: search, onSelect: { candidate in onSelect(candidate); dismiss() }, onCancel: { dismiss() })
    }

    func updateUIViewController(_ controller: PlaceChooserViewController, context: Context) {}
}
