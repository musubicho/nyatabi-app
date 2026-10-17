import SwiftUI

struct LegacyBackupsSection: View {
    let model: BackupModel
    var onOpen: (BackupModel.Item) -> Void

    private var groups: [(device: UUID?, items: [BackupModel.Item])] {
        let legacy = model.items.filter { $0.kind == .legacy }
        let grouped = Dictionary(grouping: legacy) { UUID(uuidString: $0.url.deletingLastPathComponent().lastPathComponent) }
        let own = model.install?.legacyDeviceId
        return grouped.map { (device: $0.key, items: $0.value) }.sorted { ($0.device == own ? 0 : 1, $0.device?.uuidString ?? "") < ($1.device == own ? 0 : 1, $1.device?.uuidString ?? "") }
    }

    var body: some View {
        ForEach(groups, id: \.device) { group in
            let own = group.device != nil && group.device == model.install?.legacyDeviceId
            let name = group.items.lazy.compactMap { $0.summary?.deviceName }.first
            Section {
                ForEach(group.items) { item in
                    Button { onOpen(item) } label: {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            if let summary = item.summary {
                                Text(summary.createdAt, format: .dateTime.year().month().day().hour().minute()).font(.headline)
                                Text("Old format · \(summary.byteCount.byteText)").font(.subheadline).foregroundStyle(.secondary)
                            } else {
                                Text("Old-format backup").font(.headline)
                                Text("Download to view details").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.tint(.primary).disabled(model.busy || !BillingModel.shared.isPro)
                }
                if !own, let device = group.device {
                    Button("Convert These Backups") { model.convert(device: device) }
                        .buttonStyle(.capsule(.tint))
                        .controlSize(.small)
                        .disabled(model.busy)
                }
            } header: {
                if own { Text("Older Backups from This iPhone") } else if let name { Text("Older Backups from \(name)") } else { Text("Older Backups from Another Device") }
            } footer: {
                if own {
                    Text("These are being converted to the new format. Each one is deleted after its replacement is uploaded.")
                } else {
                    Text("If that device still uses Nyatabi, it converts its own backups after it updates. Converting here moves them into this iPhone's backups and deletes the old files.")
                }
            }
            .listRowBackground(Color.cardBackground)
        }
    }
}
