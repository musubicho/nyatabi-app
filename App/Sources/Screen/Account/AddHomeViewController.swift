import AppDiagnostics
import LedgerDomain
import LedgerPersistence
import MapKit
import SwiftUI
import UIKit

final class AddHomeViewController: UIHostingController<AddHomeView> {
    private let model = AddHomeModel()

    init() {
        super.init(rootView: AddHomeView(model: model))
        title = String(localized: "Add a Home")
        navigationItem.largeTitleDisplayMode = .never
        rootView.onPick = { [weak self] center in self?.pick(center) }
        rootView.onSearch = { [weak self] in self?.search() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        model.load()
    }

    private func pick(_ center: GeoPoint) {
        let home = FrequentPlace(id: EntityID(), kind: .home, name: nil, center: center, radius: 150, origin: .pinned, state: .confirmed, createdAt: .now)
        navigationController?.pushViewController(HomePeriodViewController(home: home, isNew: true), animated: true)
    }

    private func search() {
        let region = model.suggestions.first.map { MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: $0.place.center.latitude, longitude: $0.place.center.longitude),
                                                                      latitudinalMeters: 3_000, longitudinalMeters: 3_000) }
        weak var chooser: PlaceChooserViewController?
        let controller = PlaceChooserViewController(query: "", coordinate: nil, region: region, startRegion: nil, search: { hint in
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = hint.name
            request.resultTypes = [.address, .pointOfInterest]
            if let region = chooser?.visibleRegion { request.region = region }
            let items = try? await MKLocalSearch(request: request).start().mapItems
            return (items ?? []).compactMap(PlaceSearch.makeCandidate)
        }, onSelect: { [weak self] candidate in
            self?.dismiss(animated: true) { self?.pick(GeoPoint(latitude: candidate.latitude, longitude: candidate.longitude)) }
        }, onCancel: { [weak self] in self?.dismiss(animated: true) })
        chooser = controller
        present(controller, animated: true)
    }
}

@MainActor
@Observable
final class AddHomeModel {
    struct Suggestion: Identifiable {
        var place: FootprintNights.Place
        var name: String?
        var id: String { FootprintAnalysisInput.geocodeKey(place.center) + "\(place.first.timeIntervalSince1970)" }
    }

    private(set) var suggestions: [Suggestion] = []
    private(set) var loaded = false

    func load() {
        let recorder = FootprintRecorder.shared, store = recorder.store
        let homes = recorder.places.filter { $0.kind == .home && $0.state == .confirmed }
        Task {
            let found = await Task.detached(priority: .userInitiated) { () -> [(FootprintNights.Place, FootprintStore.CityName?)] in
                FootprintNights.places((try? store.sparsePoints()) ?? [], timeZone: .current)
                    .filter { place in place.nights >= 3 && !homes.contains { $0.center.meters(to: place.center) <= $0.radius + 50 } }
                    .prefix(2)
                    .map { ($0, (try? store.cachedCityName(key: FootprintAnalysisInput.geocodeKey($0.center))) ?? nil) }
            }.value
            suggestions = found.map { place, city in
                Suggestion(place: place, name: city.map { FootprintPlaceNames.shared.name(countryCode: $0.countryCode, city: $0.city, at: place.center) })
            }
            loaded = true
            for index in suggestions.indices where suggestions[index].name == nil {
                let center = suggestions[index].place.center
                guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: center.latitude, longitude: center.longitude)),
                      let item = try? await NetworkDiagnostics.measure("maps.reverseGeocode", { try await request.mapItems.first }),
                      suggestions.indices.contains(index) else { continue }
                suggestions[index].name = item.address?.shortAddress ?? item.name
            }
        }
    }
}

struct AddHomeView: View {
    var model: AddHomeModel
    var onPick: (GeoPoint) -> Void = { _ in }
    var onSearch: () -> Void = {}

    var body: some View {
        List {
            if !model.suggestions.isEmpty {
                Section("From your footprints") {
                    ForEach(model.suggestions) { suggestion in
                        Button { onPick(suggestion.place.center) } label: {
                            TileRow(suggestion.name ?? String(localized: "Somewhere you stayed"), subtitle: detail(suggestion.place), symbol: "clock.arrow.circlepath",
                                    color: .accentColor, chevron: true)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.cardBackground)
                    }
                }
            }
            Section {
                Button(action: onSearch) {
                    TileRow(String(localized: "Search or Pick on the Map"), symbol: "magnifyingglass", color: .accentColor, chevron: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("add-home-search")
                .listRowBackground(Color.cardBackground)
            } footer: {
                Text("Footprints near a home count as everyday life for the dates you lived there.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
    }

    private func detail(_ place: FootprintNights.Place) -> String {
        let month = Date.FormatStyle.dateTime.year().month(.abbreviated)
        let recent = Date.now.timeIntervalSince(place.last) < 14 * 86_400
        let end = recent ? String(localized: "now") : place.last.formatted(month)
        let nights = String(AttributedString(localized: "^[\(place.nights) night](inflect: true)").characters)
        return String(localized: "Most nights, \(place.first.formatted(month)) – \(end)") + " · " + nights
    }
}
