import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

enum StorageSettings {
    static let keepDaysKey = "storage.keepCloudPhotosDays"

    static func autoClean() {
        let days = UserDefaults.standard.integer(forKey: keepDaysKey)
        guard days > 0 else { return }
        let store = AppServices.store
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        Task.detached(priority: .background) { try? store.evictCloudPhotoFiles(notOpenedSince: cutoff) }
    }
}

enum SystemCache {
    private static var directories: [URL] {
        [FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0], FileManager.default.temporaryDirectory]
    }

    static func size() -> Int64 {
        directories.reduce(0) { $0 + size(of: $1) } - size(of: AppServices.groupImages)
    }

    static func size(of directory: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey])?.compactMap { $0 as? URL } ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    static func clear() {
        URLCache.shared.removeAllCachedResponses()
        for directory in directories {
            for item in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            where item.standardizedFileURL != AppServices.groupImages.standardizedFileURL {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }
}

struct StorageSnapshot: Equatable {
    var usage = StorageUsage()
    var systemCache: Int64 = 0
    var groupPhotos: Int64 = 0
    var footprintBytes: Int64 = 0
    var footprintPoints: Int = 0

    var total: Int64 { usage.cloudPhotos + usage.localPhotos + usage.receiptOriginals + usage.contextCache + usage.database + systemCache + groupPhotos + footprintBytes }

    static func load() async -> StorageSnapshot {
        let store = AppServices.store
        let footprint = await FootprintRecorder.shared.storage()
        return await Task.detached(priority: .userInitiated) {
            StorageSnapshot(usage: (try? store.storageUsage()) ?? StorageUsage(), systemCache: SystemCache.size(),
                            groupPhotos: SystemCache.size(of: AppServices.groupImages), footprintBytes: footprint.bytes, footprintPoints: footprint.stats.points)
        }.value
    }
}

private enum CacheKind: CaseIterable, Identifiable {
    case cloudPhotos, groupPhotos, context, system

    var id: Self { self }

    var title: String {
        switch self {
        case .cloudPhotos: String(localized: "Cloud Chat Photos")
        case .groupPhotos: String(localized: "Group Chat Photos")
        case .context: String(localized: "AI Context Cache")
        case .system: String(localized: "System Cache")
        }
    }

    var detail: String {
        switch self {
        case .cloudPhotos: String(localized: "Kept in Cloud, downloads again when opened")
        case .groupPhotos: String(localized: "Downloads again when you open the group chat")
        case .context: String(localized: "Rebuilt with your next message")
        case .system: String(localized: "Maps and network requests")
        }
    }

    var color: Color {
        switch self {
        case .cloudPhotos: .accentColor
        case .groupPhotos: .accentColor.opacity(0.8)
        case .context: .accentColor.opacity(0.6)
        case .system: .accentColor.opacity(0.3)
        }
    }

    func bytes(_ snapshot: StorageSnapshot) -> Int64 {
        switch self {
        case .cloudPhotos: snapshot.usage.cloudPhotos
        case .groupPhotos: snapshot.groupPhotos
        case .context: snapshot.usage.contextCache
        case .system: snapshot.systemCache
        }
    }
}

extension Int64 {
    var byteText: String { formatted(.byteCount(style: .file, spellsOutZero: false)) }
}

struct StorageView: View {
    var onOpenPhotos: (StoragePhotosViewController.Kind) -> Void
    var onOpenFootprints: () -> Void = {}

    @State private var snapshot = StorageSnapshot()
    @State private var picked = Set(CacheKind.allCases)
    @State private var confirmsClear = false
    @State private var isClearing = false
    @AppStorage(StorageSettings.keepDaysKey) private var keepDays = 0
    private let billing = BillingModel.shared

    private var usage: StorageUsage { snapshot.usage }
    private var pickedBytes: Int64 { picked.reduce(0) { $0 + $1.bytes(snapshot) } }

    var body: some View {
        Form {
            Section { ring }
                .listRowBackground(Color.cardBackground)
            Section {
                ForEach(CacheKind.allCases) { kind in
                    Button { toggle(kind) } label: { cacheRow(kind) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(picked.contains(kind) ? .isSelected : [])
                }
                Button { confirmsClear = true } label: {
                    Text(pickedBytes > 0 ? "Clear \(pickedBytes.byteText)" : "Select Caches to Clear")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(pickedBytes == 0 || isClearing)
            } header: {
                Text("Cache")
            } footer: {
                Text("Cleared Cloud photos stay in Cloud and download again when you open the chat.")
            }
            .listRowBackground(Color.cardBackground)
            Section {
                Button { onOpenPhotos(.local) } label: {
                    TileRow(String(localized: "Chat Photos"), subtitle: String(localized: "Sent in Local or LobeHub mode"), symbol: "photo", color: .kin, chevron: true) {
                        Text(usage.localPhotos.byteText).monospacedDigit()
                    }
                }
                Button { onOpenPhotos(.receipts) } label: {
                    TileRow(String(localized: "Receipt Originals"), subtitle: String(localized: "Photos as taken"), symbol: "doc.text.image", color: .kin, chevron: true) {
                        Text(usage.receiptOriginals.byteText).monospacedDigit()
                    }
                }
                Button(action: onOpenFootprints) {
                    TileRow(String(localized: "Footprint Records"),
                            subtitle: String(AttributedString(localized: "^[\(snapshot.footprintPoints) point](inflect: true)").characters),
                            symbol: "mappin", color: .kin, chevron: true) {
                        Text(snapshot.footprintBytes.byteText).monospacedDigit()
                    }
                }
                .accessibilityIdentifier("storage-footprints")
                TileRow(String(localized: "Ledgers & Chats"), subtitle: String(localized: "Expenses, plans and chat text"), symbol: "cylinder.split.1x2", color: .secondary) {
                    Text(usage.database.byteText).monospacedDigit()
                }
            } header: {
                Text("Only on This iPhone")
            } footer: {
                Text("These have no other copy. Deleting them can't be undone.")
            }
            .listRowBackground(Color.cardBackground)
            if let cloud = billing.status?.storage {
                Section {
                    Button { onOpenPhotos(.group) } label: {
                        VStack(alignment: .leading, spacing: Spacing.s) {
                            TileRow(String(localized: "Cloud Photos"), symbol: "icloud", color: .accentColor, chevron: true) {
                                Text("\(cloud.used.byteText) of \(cloud.limit.byteText)").monospacedDigit()
                            }
                            ProgressView(value: min(1, Double(cloud.used) / Double(max(cloud.limit, 1))))
                                .tint(cloud.used >= cloud.limit ? .red : .accentColor)
                        }
                    }
                } header: {
                    Text("Cloud")
                } footer: {
                    Text("Your plan includes \(cloud.limit.byteText) for photos you send to group chats. When it's full, new photos can't be sent until you delete some here.")
                }
                .listRowBackground(Color.cardBackground)
            }
            Section {
                TileRow(String(localized: "Keep Cloud Photos"), symbol: "clock", color: .secondary) {
                    Picker("Keep Cloud Photos", selection: $keepDays) {
                        Text("Forever").tag(0)
                        Text("1 Month").tag(30)
                        Text("1 Week").tag(7)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
            } header: {
                Text("Auto-Clean")
            } footer: {
                Text("Cloud photos you haven't opened in that time are removed from this iPhone and download again when needed. Photos only on this iPhone are never removed automatically.")
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
        .confirmationDialog("Clear \(pickedBytes.byteText) of cache?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear Cache", role: .destructive) { Task { await clear() } }
        } message: {
            Text("Cloud photos download again when you open the chat, which needs a connection. Photos and receipts only on this iPhone aren't affected.")
        }
        .onChange(of: keepDays) { StorageSettings.autoClean() }
        .onAppear { Task { await reload() } }
    }

    private var ring: some View {
        let segments: [(Int64, Color)] = [
            (usage.cloudPhotos, CacheKind.cloudPhotos.color), (snapshot.groupPhotos, CacheKind.groupPhotos.color), (usage.contextCache, CacheKind.context.color), (snapshot.systemCache, CacheKind.system.color),
            (usage.localPhotos, .kin), (usage.receiptOriginals, .kin.opacity(0.55)), (snapshot.footprintBytes, .kin.opacity(0.75)), (usage.database, .secondary),
        ]
        let total = max(Double(snapshot.total), 1)
        var start = 0.0
        let arcs = segments.enumerated().map { index, segment in
            defer { start += Double(segment.0) / total }
            return (index, start, start + Double(segment.0) / total, segment.1)
        }
        return VStack(spacing: Spacing.m) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.06), lineWidth: 18)
                ForEach(arcs, id: \.0) { arc in
                    Circle().trim(from: arc.1, to: arc.2).stroke(arc.3, style: StrokeStyle(lineWidth: 18)).rotationEffect(.degrees(-90))
                }
                VStack(spacing: 2) {
                    Text(snapshot.total.byteText).font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                    Text("On This iPhone").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(width: 168, height: 168)
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.l)
    }

    private func cacheRow(_ kind: CacheKind) -> some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: picked.contains(kind) ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(picked.contains(kind) ? Color.accentColor : Color(uiColor: .tertiaryLabel))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Spacing.s) {
                    Circle().fill(kind.color).frame(width: 8, height: 8)
                    Text(kind.title).font(.body.weight(.medium))
                }
                Text(kind.detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: Spacing.s)
            Text(kind.bytes(snapshot).byteText).monospacedDigit().foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func toggle(_ kind: CacheKind) {
        if picked.contains(kind) { picked.remove(kind) } else { picked.insert(kind) }
    }

    private func reload() async {
        snapshot = await StorageSnapshot.load()
        await billing.refresh()
    }

    private func clear() async {
        isClearing = true
        let kinds = picked
        let store = AppServices.store
        if kinds.contains(.groupPhotos) { GroupImageCache.shared.clear() }
        await Task.detached(priority: .userInitiated) {
            if kinds.contains(.cloudPhotos) { try? store.clearCloudPhotoFiles() }
            if kinds.contains(.context) { try? store.clearContextCache() }
            if kinds.contains(.system) { SystemCache.clear() }
        }.value
        snapshot = await StorageSnapshot.load()
        isClearing = false
    }
}

final class StorageViewController: UIHostingController<StorageView> {
    init() {
        super.init(rootView: StorageView(onOpenPhotos: { _ in }))
        title = String(localized: "Storage")
        rootView = StorageView(onOpenPhotos: { [weak self] kind in
            self?.navigationController?.pushViewController(StoragePhotosViewController(kind: kind), animated: true)
        }, onOpenFootprints: { [weak self] in
            self?.navigationController?.pushViewController(FootprintDataViewController(), animated: true)
        })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
