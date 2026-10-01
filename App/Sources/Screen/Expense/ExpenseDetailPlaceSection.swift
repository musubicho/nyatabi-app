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
                        .disabled(isReadOnly)
                    }
                }
                .padding(.vertical, Spacing.xs)
            } else if let hint = decodedHint {
                Button("重新搜索地点", systemImage: "magnifyingglass") { searchRequest = .hint(hint) }
                    .disabled(isReadOnly)
            } else {
                Button {
                    searchRequest = .name("")
                } label: {
                    Label { Text("添加地点") } icon: {
                        MusubiIcon(symbol: "mappin.and.ellipse", size: 20)
                    }
                }
                .disabled(isReadOnly)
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
            if place.provider == "osm" { OpenStreetMapCredit() }
        }
    }

    private var title: String {
        if let branch = place.branch, !branch.isEmpty { return "\(place.name) \(branch)" }
        return place.name
    }
}

struct PlaceResultsSheet: View {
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
    @State private var searchID = EntityID()

    var body: some View {
        NavigationStack {
            List {
                if searching {
                    ProgressView("搜索中…")
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                } else if candidates.isEmpty {
                    Section { mapPickerLink(title: "在地图上选点", subtitle: "拖动地图，把图钉对准位置") }
                        .listRowBackground(Color.cardBackground)
                } else {
                    Group {
                        Section("搜索结果") {
                            ForEach(candidates, id: \.self) { candidate in
                                Button { select(candidate) } label: { CandidateRow(candidate: candidate) }
                            }
                        }
                        Section { mapPickerLink(title: "没找到？在地图上选点", subtitle: nil) }
                    }
                    .listRowBackground(Color.cardBackground)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .listSectionSpacing(Spacing.l)
            .overlay {
                if !searching && candidates.isEmpty {
                    ContentUnavailableView {
                        Label {
                            Text(searched ? "没有找到地点" : "搜索店名或地址")
                        } icon: {
                            MusubiIcon(symbol: "mappin.and.ellipse", size: 36)
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 56, height: 56)
                                .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                        }
                    } description: {
                        Text(searched ? "换个关键词，或在地图上选点" : "加上城市或商圈更准，比如“新宿 一兰”")
                    }
                    .allowsHitTesting(false)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { searchField }
            .background(Color.pageBackground)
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
                    searchID = EntityID()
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

    private var searchField: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("店名、地址或城市", text: $query)
                .submitLabel(.search)
                .onSubmit(submitSearch)
                .accessibilityLabel("搜索地点关键词")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("清除")
            }
        }
        .capsuleField()
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .background(Color.pageBackground)
    }

    private func mapPickerLink(title: String, subtitle: String?) -> some View {
        NavigationLink {
            PlaceMapPicker(
                initialCoordinate: initialCoordinate ?? candidates.first.map {
                    CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                },
                onSelect: select
            )
        } label: {
            HStack(spacing: Spacing.m) {
                IconTile(symbol: "map", color: .accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium))
                    if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func submitSearch() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        request = PlaceHint(name: text)
        searchID = EntityID()
    }

    private func select(_ candidate: Candidate) {
        onSelect(candidate)
        dismiss()
    }
}

private extension View {
    func capsuleField() -> some View {
        padding(.horizontal, 14)
            .frame(height: 44)
            .background(Color.cardBackground, in: Capsule())
            .overlay(Capsule().strokeBorder(Color(uiColor: .separator).opacity(0.3)))
    }
}

private struct CandidateRow: View {
    var candidate: Candidate

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            IconTile(
                symbol: candidate.category == nil ? "mappin" : CategoryStyle.symbol(for: candidate.category),
                color: Color(uiColor: CategoryStyle.color(for: candidate.category))
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                if let address = candidate.address, !address.isEmpty {
                    Text(address)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if candidate.provider == "osm" { OpenStreetMapCredit() }
            }
        }
    }
}

private struct OpenStreetMapCredit: View {
    var body: some View {
        Text("© OpenStreetMap 贡献者")
            .font(.caption2)
            .foregroundStyle(.tertiary)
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
                MusubiIcon(symbol: "mappin", size: 40, monochrome: true)
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                    .offset(y: -16)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    HStack {
                        Label("拖动地图，把图钉对准位置", systemImage: "hand.draw")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: Spacing.s)
                        if let coordinate {
                            Text(String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                    TextField("地点名称（必填）", text: $name)
                        .accessibilityLabel("地图选点名称")
                        .capsuleField()
                    Button {
                        guard let coordinate else { return }
                        onSelect(Candidate(
                            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            latitude: coordinate.latitude, longitude: coordinate.longitude
                        ))
                    } label: {
                        Text("使用这个地点").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(coordinate == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(Spacing.l)
                .background {
                    UnevenRoundedRectangle(topLeadingRadius: Spacing.xl, topTrailingRadius: Spacing.xl, style: .continuous)
                        .fill(Color.pageBackground)
                        .shadow(color: .black.opacity(0.08), radius: 12, y: -2)
                        .ignoresSafeArea(edges: .bottom)
                }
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
