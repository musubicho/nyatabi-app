import LedgerPersistence
import SwiftUI
import UIKit

struct BackupView: View {
    @State private var model = BackupModel.shared
    var onOpen: (BackupModel.Item) -> Void = { _ in }
    var onOpenDevice: (UUID) -> Void = { _ in }
    var onPro: () -> Void = {}

    private var snapshots: [BackupModel.Item] { model.items.filter { $0.kind == .snapshot } }
    private var own: [BackupModel.Item] { snapshots.filter { $0.deviceId != nil && $0.deviceId == model.install?.deviceId } }
    private var devices: [(id: UUID, items: [BackupModel.Item])] {
        let others = snapshots.filter { $0.deviceId != nil && $0.deviceId != model.install?.deviceId }
        return Dictionary(grouping: others) { $0.deviceId ?? UUID() }.map { (id: $0.key, items: $0.value) }
            .sorted { ($0.items.first?.summary?.createdAt ?? .distantPast) > ($1.items.first?.summary?.createdAt ?? .distantPast) }
    }
    private var locked: Bool { !BillingModel.shared.isPro }

    var body: some View {
        Form {
            if AppServices.needsDataRecovery {
                Section { Text("Nyatabi couldn't open your local data. You can restore an iCloud backup. Your existing files are kept until a restore succeeds.") }
                    .listRowBackground(Color.cardBackground)
            }
            Section { BackupStatusCard(model: model, ownPoints: own.count, onPro: onPro) }
                .listRowBackground(Color.cardBackground)
            Section {
                TileRow(String(localized: "Automatic Backups"), subtitle: String(localized: "When data changes, at most once a day"), symbol: "arrow.2.squarepath", color: .accentColor) {
                    Toggle("Automatic Backups", isOn: Binding(get: { model.automatic }, set: model.setAutomatic))
                        .labelsHidden()
                        .tint(.green)
                        .disabled(model.busy || AppServices.needsDataRecovery || locked || !model.available)
                        .accessibilityIdentifier("backup-automatic")
                }
            }
            .listRowBackground(Color.cardBackground)
            if let update = AppMigrationCoordinator.shared.states.first(where: { $0.id == LegacyBackupMigration.live.id && $0.phase != .completed }) {
                Section {
                    Button { DataUpdatesViewController.open() } label: {
                        TileRow(DataUpdateText.title(update), subtitle: DataUpdateText.status(update), symbol: "folder", color: .kin, chevron: true)
                    }
                    .tint(.primary)
                }
                .listRowBackground(Color.cardBackground)
            }
            if !own.isEmpty {
                Section {
                    ForEach(own) { item in pointRow(item, latest: item.id == own.first?.id) }
                } header: {
                    HStack {
                        Text("This iPhone")
                        Spacer()
                        Text("Keeps the latest 7")
                    }
                }
                .listRowBackground(Color.cardBackground)
            }
            if !devices.isEmpty {
                Section("Other Devices") {
                    ForEach(devices, id: \.id) { device in
                        Button { onOpenDevice(device.id) } label: {
                            TileRow(device.items.lazy.compactMap { $0.summary?.deviceName }.first ?? String(localized: "Another Device"),
                                    subtitle: deviceSubtitle(device.items), symbol: "icloud", color: .secondary, chevron: true)
                        }
                        .tint(.primary)
                        .disabled(locked)
                    }
                }
                .listRowBackground(Color.cardBackground)
            }
            if model.available, model.lastSuccess != nil, let browse = browseURL {
                Section {
                    Button { UIApplication.shared.open(browse) } label: {
                        TileRow(String(localized: "Ledger Spreadsheets"), subtitle: String(localized: "Open the Browse folder in Files"), symbol: "tablecells", color: .kin, chevron: true)
                    }
                    .tint(.primary)
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Restore points share files. Backups stay in your iCloud Drive.")
                        if model.saved.browseStale == true {
                            Text("Some spreadsheets couldn't be updated. They'll be updated again with the next backup.")
                        }
                    }
                }
                .listRowBackground(Color.cardBackground)
            }
            LegacyBackupsSection(model: model, onOpen: onOpen)
        }
        .settingsStyle()
        .task { await model.start() }
    }

    private func pointRow(_ item: BackupModel.Item, latest: Bool) -> some View {
        Button { onOpen(item) } label: { BackupPointRow(item: item, latest: latest) }
            .tint(.primary)
            .disabled(locked || model.busy)
    }

    private func deviceSubtitle(_ items: [BackupModel.Item]) -> String {
        guard let latest = items.lazy.compactMap(\.summary).first else { return String(localized: "\(items.count) restore points") }
        return String(localized: "\(items.count) restore points · latest \(latest.createdAt.backupLabel)")
    }

    private var browseURL: URL? {
        guard let container = model.container, let install = model.install else { return nil }
        let folder = model.libraryPath(container: container, account: model.account, install: install).url.appendingPathComponent("Browse")
        return folder.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).flatMap { URL(string: "shareddocuments://" + $0) }
    }
}

struct BackupPointRow: View {
    let item: BackupModel.Item
    var latest = false

    var body: some View {
        HStack(spacing: Spacing.m) {
            IconTile(symbol: "clock", color: latest ? .accentColor : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Spacing.xs) {
                    Text(item.summary?.createdAt.backupLabel ?? String(localized: "Restore Point in iCloud")).font(.body.weight(.medium))
                    if latest {
                        Text("Latest").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                Group {
                    if let summary = item.summary {
                        Text("\(summary.ledgerCount) ledgers · \(summary.expenseCount) expenses")
                    } else {
                        Text("Download to see details")
                    }
                }
                .font(.footnote).foregroundStyle(.secondary)
                if let progress = item.progress, progress < 1 {
                    ProgressView(value: progress).tint(.accentColor).accessibilityLabel("Uploading backup")
                }
            }
            Spacer(minLength: Spacing.s)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}

final class BackupViewController: UIHostingController<BackupView> {
    init() {
        super.init(rootView: BackupView())
        title = String(localized: "iCloud Backup")
        rootView.onOpen = { [weak self] item in self?.navigationController?.pushViewController(BackupPointViewController(item: item), animated: true) }
        rootView.onOpenDevice = { [weak self] device in self?.navigationController?.pushViewController(BackupDeviceViewController(deviceId: device), animated: true) }
        rootView.onPro = { [weak self] in self?.present(PaywallViewController(context: .backup), animated: true) }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }
}
