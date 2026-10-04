import LedgerDomain
import LedgerPersistence
import MapKit
import SwiftUI

struct ExpensePlaceSection: View {
    var expenseId: EntityID
    var ledgerId: EntityID
    var occurredAt: Date
    var place: Place?
    var placeQuery: String?
    var isReadOnly: Bool
    var onOpenMap: (EntityID) -> Void

    @State private var errorMessage: String?
    @State private var searchRequest: PlaceSearchRequest?

    var body: some View {
        Section("Place") {
            if let place {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Button { onOpenMap(place.id) } label: { PlaceSnapshotView(place: place) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Show on Map")
                    HStack(spacing: Spacing.s) {
                        PlaceSummary(place: place)
                        Spacer(minLength: 0)
                        Button { navigate(to: place) } label: {
                            Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                                .frame(width: 36, height: 36)
                                .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Directions Here")
                        Menu {
                            Button("Change Place", systemImage: "arrow.2.squarepath") {
                                searchRequest = .name(place.name)
                            }
                            Button("Remove Place", systemImage: "trash", role: .destructive) { removePlace() }
                        } label: {
                            Image(systemName: "ellipsis")
                                .foregroundStyle(.primary)
                                .frame(width: 36, height: 36)
                                .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Change or Remove Place")
                        .disabled(isReadOnly)
                    }
                }
                .padding(.vertical, Spacing.xs)
            } else if let hint = decodedHint {
                Button("Search for Place Again", systemImage: "magnifyingglass") { searchRequest = .hint(hint) }
                    .disabled(isReadOnly)
            } else {
                Button {
                    searchRequest = .name("")
                } label: {
                    Label { Text("Add Place") } icon: {
                        MusubiIcon(symbol: "mappin.and.ellipse", size: 20)
                    }
                }
                .disabled(isReadOnly)
            }
        }
        .alert("Couldn't update the place", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .sheet(item: $searchRequest) { request in
            PlaceResultsSheet(
                initialHint: request.hint,
                initialCoordinate: place.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) },
                startRegion: { await PlaceSearch.destinationRegion(ledgerId: ledgerId, date: occurredAt) },
                search: { hint in await PlaceSearch.search(hint: hint, ledgerId: ledgerId, occurredAt: occurredAt, expenseId: expenseId) },
                onSelect: { candidate in
                    // Clear the request before the store refreshes the hosting view.
                    searchRequest = nil
                    setPlace(candidate)
                }
            )
        }
    }

    private var decodedHint: PlaceHint? {
        guard let placeQuery, let data = placeQuery.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(PlaceHint.self, from: data)
    }

    private func navigate(to place: Place) {
        let item = MKMapItem(location: CLLocation(latitude: place.latitude, longitude: place.longitude), address: nil)
        item.name = place.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }

    private func setPlace(_ candidate: Candidate) {
        do { try AppServices.store.setExpensePlace(expenseId: expenseId, candidate: candidate) }
        catch { errorMessage = error.localizedDescription }
    }

    private func removePlace() {
        do { try AppServices.store.setExpensePlace(expenseId: expenseId, candidate: nil) }
        catch { errorMessage = error.localizedDescription }
    }
}

private enum PlaceSearchRequest: Identifiable {
    case hint(PlaceHint)
    case name(String)

    var id: String {
        switch self {
        case .hint(let hint): "hint-\(hint.name)-\(hint.branch ?? "")-\(hint.address ?? "")"
        case .name(let name): "name-\(name)"
        }
    }

    var hint: PlaceHint {
        switch self {
        case .hint(let hint): hint
        case .name(let name): PlaceHint(name: name)
        }
    }
}

private struct PlaceSummary: View {
    var place: Place

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.body.weight(.medium))
                .lineLimit(1)
            if let address = place.address, !address.isEmpty {
                Text(address)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if place.provider == "osm" { OpenStreetMapCredit() }
        }
    }

    private var title: String {
        if let branch = place.branch, !branch.isEmpty { return "\(place.name) \(branch)" }
        return place.name
    }
}

private struct PlaceSnapshotView: View {
    var place: Place

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(Color(.secondarySystemBackground))
                if failed { Label("Map unavailable", systemImage: "map").font(.caption).foregroundStyle(.secondary) }
                else { ProgressView() }
            }
        }
        .frame(height: 120)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Spacing.m, style: .continuous))
        .task(id: place.id) { await loadSnapshot() }
    }

    private func loadSnapshot() async {
        image = nil
        failed = false
        if let cached = PlaceSnapshotCache.shared.image(for: place.id) {
            image = cached
            return
        }
        let coordinate = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: coordinate, latitudinalMeters: 400, longitudinalMeters: 400)
        options.size = CGSize(width: 360, height: 280)
        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else {
            if !Task.isCancelled { failed = true }
            return
        }
        let rendered = Self.render(snapshot: snapshot, coordinate: coordinate)
        PlaceSnapshotCache.shared.store(rendered, for: place.id)
        image = rendered
    }

    private static func render(snapshot: MKMapSnapshotter.Snapshot, coordinate: CLLocationCoordinate2D) -> UIImage {
        UIGraphicsImageRenderer(size: snapshot.image.size).image { _ in
            snapshot.image.draw(at: .zero)
            let point = snapshot.point(for: coordinate)
            let pin = UIImage(systemName: "mappin.circle.fill")?.withTintColor(UIColor(resource: .accent), renderingMode: .alwaysOriginal)
            pin?.draw(at: CGPoint(x: point.x - 12, y: point.y - 24))
        }
    }
}

@MainActor
private final class PlaceSnapshotCache {
    static let shared = PlaceSnapshotCache()
    private var images: [EntityID: UIImage] = [:]

    func image(for placeId: EntityID) -> UIImage? { images[placeId] }
    func store(_ image: UIImage, for placeId: EntityID) { images[placeId] = image }
}
