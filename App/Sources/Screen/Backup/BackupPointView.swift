import SwiftUI
import UIKit

struct BackupPointView: View {
    let item: BackupModel.Item
    @State private var model = BackupModel.shared
    var onRestore: () -> Void = {}

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.summary?.deviceName ?? String(localized: "Restore Point in iCloud")).font(.footnote).foregroundStyle(.secondary)
                    Text(item.summary?.createdAt.backupLabel ?? "—").font(.system(.title, design: .rounded, weight: .bold))
                    if let summary = item.summary {
                        HStack(alignment: .top) {
                            stat(summary.ledgerCount, "Ledgers")
                            stat(summary.expenseCount, "Expenses")
                            if let photos = summary.mediaCount { stat(photos, "Photos") }
                        }
                        .padding(.top, Spacing.m)
                        .overlay(alignment: .top) { Divider().padding(.top, Spacing.s) }
                    }
                }
                .padding(.vertical, Spacing.xs)
            }
            .listRowBackground(Color.cardBackground)
            if let summary = item.summary {
                Section {
                    TileRow(String(localized: "Size"), symbol: "icloud", color: .secondary) { Text(summary.byteCount.byteText) }
                    if summary.missingCloudImages > 0 {
                        Text("\(summary.missingCloudImages) cloud photos are not included in this backup.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if summary.omittedFiles > 0 {
                        Text("\(summary.omittedFiles) unavailable or previously removed image files are not included.").font(.footnote).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Restoring replaces all ledgers on this iPhone with this version. You'll see what's inside before anything is replaced.")
                }
                .listRowBackground(Color.cardBackground)
            } else {
                Section {} footer: { Text("Details appear after the restore point downloads.") }
            }
        }
        .settingsStyle()
        .safeAreaInset(edge: .bottom) {
            Button(action: onRestore) {
                Text("Restore This Version").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(model.busy || !BillingModel.shared.isPro)
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.s)
            .accessibilityIdentifier("backup-restore")
        }
    }

    private func stat(_ value: Int, _ label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value, format: .number).font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

final class BackupPointViewController: UIHostingController<BackupPointView> {
    private let item: BackupModel.Item

    init(item: BackupModel.Item) {
        self.item = item
        super.init(rootView: BackupPointView(item: item))
        title = String(localized: "Restore Point")
        rootView.onRestore = { [weak self] in self?.startRestore() }
        if item.kind == .snapshot {
            let delete = UIAction(title: String(localized: "Delete Restore Point"), musubi: "trash", attributes: .destructive) { [weak self] _ in self?.confirmDelete() }
            navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [delete]))
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    private func startRestore() {
        BackupModel.shared.prepare(item)
        RestoreSheetViewController.present(item: item, from: self)
    }

    private func confirmDelete() {
        let alert = UIAlertController(title: String(localized: "Delete this restore point from iCloud?"),
                                      message: String(localized: "This deletes only the backup. Your current ledgers and chats stay on this iPhone."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Delete"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            BackupModel.shared.delete(item)
            navigationController?.popViewController(animated: true)
        })
        present(alert, animated: true)
    }
}

struct BackupDeviceView: View {
    let deviceId: UUID
    @State private var model = BackupModel.shared
    var onOpen: (BackupModel.Item) -> Void = { _ in }

    private var items: [BackupModel.Item] { model.items.filter { $0.kind == .snapshot && $0.deviceId == deviceId } }

    var body: some View {
        Form {
            Section {
                ForEach(items) { item in
                    Button { onOpen(item) } label: { BackupPointRow(item: item, latest: item.id == items.first?.id) }
                        .tint(.primary)
                        .disabled(model.busy)
                }
            } footer: {
                Text("Restore points that another device backed up to this iCloud account.")
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
    }
}

final class BackupDeviceViewController: UIHostingController<BackupDeviceView> {
    init(deviceId: UUID) {
        super.init(rootView: BackupDeviceView(deviceId: deviceId))
        title = BackupModel.shared.items.lazy.filter { $0.deviceId == deviceId }.compactMap { $0.summary?.deviceName }.first ?? String(localized: "Another Device")
        rootView.onOpen = { [weak self] item in self?.navigationController?.pushViewController(BackupPointViewController(item: item), animated: true) }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }
}
