import LedgerDomain
import LedgerPersistence
import MapKit
import SwiftUI

struct ExpensePlaceSection: View {
    var expenseId: UUID
    var ledgerId: UUID
    var occurredAt: Date
    var place: Place?
    var placeQuery: String?
    var onOpenMap: (UUID) -> Void

    @State private var errorMessage: String?
    @State private var searchRequest: PlaceSearchRequest?

    var body: some View {
        Section("地点") {
            if let place {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Button { onOpenMap(place.id) } label: { PlaceSnapshotView(place: place) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("在地图中查看")
                    HStack(spacing: Spacing.s) {
                        PlaceSummary(place: place)
                        Spacer(minLength: 0)
                        Button { navigate(to: place) } label: {
                            Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                                .frame(width: 36, height: 36)
                                .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("导航到这里")
                        Menu {
                            Button("更换地点", systemImage: "arrow.2.squarepath") {
                                searchRequest = .name(place.name)
                            }
                            Button("移除地点", systemImage: "trash", role: .destructive) { removePlace() }
                        } label: {
                            Image(systemName: "ellipsis")
                                .foregroundStyle(.primary)
                                .frame(width: 36, height: 36)
                                .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("更换或移除地点")
                    }
                }
                .padding(.vertical, Spacing.xs)
            } else if let hint = decodedHint {
                Button("重新搜索地点", systemImage: "magnifyingglass") { searchRequest = .hint(hint) }
            } else {
                Button("添加地点", systemImage: "mappin.and.ellipse") {
                    searchRequest = .name("")
                }
            }
        }
        .alert("地点更新失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .sheet(item: $searchRequest) { request in
            PlaceResultsSheet(
                initialHint: request.hint,
                initialCoordinate: place.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) },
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
        }
    }

    private var title: String {
        if let branch = place.branch, !branch.isEmpty { return "\(place.name) \(branch)" }
        return place.name
    }
}

private struct PlaceResultsSheet: View {
    var initialHint: PlaceHint
    var initialCoordinate: CLLocationCoordinate2D?
    var search: (PlaceHint) async -> [Candidate]
    var onSelect: (Candidate) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var candidates: [Candidate] = []
    @State private var searching = false
    @State private var searched = false
    @State private var request: PlaceHint?
    @State private var searchID = UUID()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    TextField("店名、地址或城市", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.search)
                        .onSubmit(submitSearch)
                        .accessibilityLabel("搜索地点关键词")
                    Button("搜索", action: submitSearch)
                        .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding()
                List {
                    NavigationLink {
                        PlaceMapPicker(
                            initialCoordinate: initialCoordinate ?? candidates.first.map {
                                CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                            },
                            onSelect: select
                        )
                    } label: {
                        Label("在地图上选点", systemImage: "map")
                    }
                    if searching {
                        ProgressView("搜索中…")
                    } else if candidates.isEmpty {
                        Text(searched ? "没有找到地点，请修改关键词或在地图上选点" : "输入店名或地址，也可以直接在地图上选点")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(candidates, id: \.self) { candidate in
                            Button { select(candidate) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(candidate.name)
                                    if let address = candidate.address {
                                        Text(address).font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择地点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                guard request == nil, !searched else { return }
                query = initialHint.address?.isEmpty == false ? initialHint.address! :
                    [initialHint.name, initialHint.branch, initialHint.area].compactMap { $0 }.joined(separator: " ")
                if !query.isEmpty {
                    request = initialHint
                    searchID = UUID()
                }
            }
            .task(id: searchID) {
                guard let request else { return }
                searching = true
                candidates = []
                let results = await search(request)
                guard !Task.isCancelled else { return }
                candidates = results
                searching = false
                searched = true
            }
        }
    }

    private func submitSearch() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        request = PlaceHint(name: text)
        searchID = UUID()
    }

    private func select(_ candidate: Candidate) {
        onSelect(candidate)
        dismiss()
    }
}

private struct PlaceMapPicker: View {
    var onSelect: (Candidate) -> Void

    @State private var position: MapCameraPosition
    @State private var coordinate: CLLocationCoordinate2D?
    @State private var name = ""

    init(initialCoordinate: CLLocationCoordinate2D?, onSelect: @escaping (Candidate) -> Void) {
        self.onSelect = onSelect
        _coordinate = State(initialValue: initialCoordinate)
        _position = State(initialValue: initialCoordinate.map {
            .region(MKCoordinateRegion(center: $0, latitudinalMeters: 1_000, longitudinalMeters: 1_000))
        } ?? .automatic)
    }

    var body: some View {
        Map(position: $position)
            .onMapCameraChange(frequency: .continuous) { context in
                coordinate = context.region.center
            }
            .overlay {
                Image(systemName: "mappin")
                    .font(.largeTitle)
                    .foregroundStyle(.red)
                    .offset(y: -16)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 12) {
                    Text("拖动地图，将图钉对准地点").font(.subheadline)
                    TextField("地点名称（必填）", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("地图选点名称")
                    if let coordinate {
                        Text(String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Button("使用这个地点") {
                        guard let coordinate else { return }
                        onSelect(Candidate(
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            latitude: coordinate.latitude, longitude: coordinate.longitude
                        ))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(coordinate == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding()
                .background(.regularMaterial)
            }
            .navigationTitle("地图选点")
            .navigationBarTitleDisplayMode(.inline)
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
                if failed { Label("地图暂不可用", systemImage: "map").font(.caption).foregroundStyle(.secondary) }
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
            let pin = UIImage(systemName: "mappin.circle.fill")?.withTintColor(.systemRed, renderingMode: .alwaysOriginal)
            pin?.draw(at: CGPoint(x: point.x - 12, y: point.y - 24))
        }
    }
}

@MainActor
private final class PlaceSnapshotCache {
    static let shared = PlaceSnapshotCache()
    private var images: [UUID: UIImage] = [:]

    func image(for placeId: UUID) -> UIImage? { images[placeId] }
    func store(_ image: UIImage, for placeId: UUID) { images[placeId] = image }
}
