import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

struct StoragePhotosView: View {
    enum Kind { case local, cloud, receipts }

    private struct Item: Identifiable, Hashable {
        let id: EntityID
        let byteCount: Int64
    }

    private struct Group: Identifiable {
        let id: String
        let title: String
        let items: [Item]
        var byteCount: Int64 { items.reduce(0) { $0 + $1.byteCount } }
    }

    let kind: Kind
    @State private var groups: [Group] = []
    @State private var selected: Set<EntityID> = []
    @State private var confirmsDelete = false
    @State private var isDeleting = false
    @State private var error: String?

    private var selectedBytes: Int64 { groups.flatMap(\.items).filter { selected.contains($0.id) }.reduce(0) { $0 + $1.byteCount } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.xl) {
                Text(note).font(.footnote).foregroundStyle(.secondary)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                if groups.isEmpty {
                    ContentUnavailableView { Label("Nothing Here", musubi: "photo.on.rectangle", size: 56) } description: { Text("Nothing is stored here yet.") }
                }
                ForEach(groups) { group in section(group) }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, 96)
        }
        .background(Color.pageBackground)
        .safeAreaInset(edge: .bottom) {
            if !selected.isEmpty { deleteBar }
        }
        .confirmationDialog("Delete \(selected.count) items?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
        } message: {
            Text(note)
        }
        .task { await load() }
    }

    private var note: String {
        switch kind {
        case .local: String(localized: "Only on this iPhone. Deleting can't be undone.")
        case .cloud: String(localized: "Deleting removes the photo from Cloud and from this iPhone.")
        case .receipts: String(localized: "Deleting removes only the original photo. The receipt, its record and the copy read by the AI stay.")
        }
    }

    private func section(_ group: Group) -> some View {
        let all = group.items.allSatisfy { selected.contains($0.id) }
        return VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title).font(.headline)
                    Text("\(group.items.count) items · \(group.byteCount.byteText)").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                Button(all ? "Deselect All" : "Select All") {
                    let ids = Set(group.items.map(\.id))
                    if all { selected.subtract(ids) } else { selected.formUnion(ids) }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.xs), count: 3), spacing: Spacing.xs) {
                ForEach(group.items) { item in
                    StoredPhotoTile(kind: kind, id: item.id, isSelected: selected.contains(item.id)) {
                        if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
                    }
                }
            }
        }
    }

    private var deleteBar: some View {
        HStack {
            Text("\(selected.count) selected · \(selectedBytes.byteText)").monospacedDigit()
            Spacer()
            Button(role: .destructive) { confirmsDelete = true } label: { Label("Delete", musubi: "trash") }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .disabled(isDeleting)
        }
        .padding(.leading, Spacing.l)
        .padding(.trailing, Spacing.s)
        .padding(.vertical, Spacing.s)
        .background(Color.cardBackground, in: Capsule())
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, Spacing.s)
    }

    private func load() async {
        let kind = kind
        let store = AppServices.store
        groups = await Task.detached(priority: .userInitiated) {
            switch kind {
            case .local, .cloud:
                return ((try? store.photoGroups(source: kind == .cloud ? .cloud : .local)) ?? []).map { group in
                    Group(id: group.id.description, title: group.ledgerName ?? String(localized: "Home Chat"),
                          items: group.photos.map { Item(id: $0.id, byteCount: $0.byteCount) })
                }
            case .receipts:
                let originals = (try? store.receiptOriginals()) ?? []
                return Dictionary(grouping: originals, by: \.ledgerName)
                    .map { Group(id: $0.key, title: $0.key, items: $0.value.map { Item(id: $0.id, byteCount: $0.byteCount) }) }
                    .sorted { $0.byteCount > $1.byteCount }
            }
        }.value
        selected.formIntersection(groups.flatMap(\.items).map(\.id))
    }

    private func delete() async {
        isDeleting = true
        defer { isDeleting = false }
        let ids = Array(selected)
        let store = AppServices.store
        do {
            switch kind {
            case .local: try store.deleteImages(ids: ids)
            case .receipts: try store.deleteReceiptOriginals(ids: ids)
            case .cloud:
                guard let token = AISource.sessionToken else { return }
                for start in stride(from: 0, to: ids.count, by: 100) {
                    let deleted = try await AppServices.relay.deleteImages(sessionToken: token, ids: Array(ids[start..<min(start + 100, ids.count)]))
                    try store.deleteImages(ids: deleted)
                }
                await BillingModel.shared.refresh()
            }
            error = nil
            selected = []
        } catch {
            self.error = error.localizedDescription
        }
        await load()
    }
}

private struct StoredPhotoTile: View {
    let kind: StoragePhotosView.Kind
    let id: EntityID
    let isSelected: Bool
    let toggle: () -> Void
    @State private var image: UIImage?

    var body: some View {
        Button(action: toggle) {
            Color.cardBackground
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        MusubiIcon(symbol: kind == .cloud ? "icloud" : "photo", size: 28).opacity(0.5)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: Spacing.s, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 3)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Color.accentColor : .white)
                        .shadow(radius: isSelected ? 0 : 2)
                        .padding(Spacing.xs)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photo")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .task(id: id) {
            let kind = kind, id = id, store = AppServices.store
            image = await Task.detached(priority: .utility) {
                let data = kind == .receipts ? (try? store.receiptImage(id: id, original: false)) : (try? store.messageImageData(id: id)) ?? nil
                return data.flatMap(UIImage.init(data:))?.preparingThumbnail(of: CGSize(width: 240, height: 240))
            }.value
        }
    }
}

final class StoragePhotosViewController: UIHostingController<StoragePhotosView> {
    init(kind: StoragePhotosView.Kind) {
        super.init(rootView: StoragePhotosView(kind: kind))
        title = switch kind {
        case .local: String(localized: "Chat Photos")
        case .cloud: String(localized: "Cloud Photos")
        case .receipts: String(localized: "Receipt Originals")
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
