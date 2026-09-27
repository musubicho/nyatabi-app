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
    @State private var nameInput = ""
    @State private var showNameAlert = false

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
                                nameInput = place.name
                                showNameAlert = true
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
                    nameInput = ""
                    showNameAlert = true
                }
            }
        }
        .alert("地点更新失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .alert("地点名称", isPresented: $showNameAlert) {
            TextField("店名", text: $nameInput)
            Button("搜索") {
                let trimmed = nameInput.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { return }
                searchRequest = .name(trimmed)
            }
            Button("取消", role: .cancel) {}
        }
        .sheet(item: $searchRequest) { request in
            PlaceResultsSheet(
                search: { await PlaceSearch.search(hint: request.hint, ledgerId: ledgerId, occurredAt: occurredAt) },
                onSelect: setPlace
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
    var search: () async -> [Candidate]
    var onSelect: (Candidate) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .searching

    private enum Phase {
        case searching
        case empty
        case results([Candidate])
    }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .searching:
                    ProgressView("搜索中…")
                case .empty:
                    ContentUnavailableView("没有找到地点", systemImage: "mappin.slash")
                case .results(let candidates):
                    List(candidates, id: \.self) { candidate in
                        Button {
                            onSelect(candidate)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.name)
                                if let address = candidate.address {
                                    Text(address)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("搜索地点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task {
                let results = await search()
                phase = results.isEmpty ? .empty : .results(results)
            }
        }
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
