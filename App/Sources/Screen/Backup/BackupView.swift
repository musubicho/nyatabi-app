import LedgerPersistence
import SwiftUI
import UIKit

struct BackupView: View {
    @State private var model = BackupModel.shared
    @State private var selected: BackupModel.Item?
    @State private var deleting: BackupModel.Item?
    @State private var showsPro = false

    private var snapshots: [BackupModel.Item] { model.items.filter { $0.kind == .snapshot } }

    var body: some View {
        Form {
            if AppServices.needsDataRecovery {
                Section { Text("Nyatabi couldn't open your local data. You can restore an iCloud backup. Your existing files are kept until a restore succeeds.") }
                    .listRowBackground(Color.cardBackground)
            }
            Section {
                Toggle("Automatic Backups", isOn: Binding(get: { model.automatic }, set: model.setAutomatic))
                    .disabled(model.busy || AppServices.needsDataRecovery || !BillingModel.shared.isPro || !model.available)
                    .accessibilityIdentifier("backup-automatic")
                if let backup = model.lastSuccess {
                    LabeledContent("Last Successful Backup", value: backup.createdAt.formatted(date: .abbreviated, time: .shortened))
                    Text("\(backup.deviceName) · \(backup.byteCount.byteText)").foregroundStyle(.secondary)
                    if let added = backup.addedBytes { Text("This backup added \(added.byteText) to iCloud.").font(.footnote).foregroundStyle(.secondary) }
                    if let total = model.saved.libraryBytes { Text("All backups from this iPhone use \(total.byteText) in total.").font(.footnote).foregroundStyle(.secondary) }
                    if model.saved.browseStale == true { Text("Some spreadsheets in the “Browse” folder couldn't be updated. They'll be updated again with the next backup.").font(.footnote).foregroundStyle(.secondary) }
                } else {
                    Text("No backup has finished uploading yet.").foregroundStyle(.secondary)
                }
                Button("Back Up Now") { model.backUp() }
                    .disabled(model.busy || AppServices.needsDataRecovery || model.waitingToUpload || !model.available || !BillingModel.shared.isPro)
                    .accessibilityIdentifier("backup-now")
                if !BillingModel.shared.isPro {
                    Button("Upgrade to Nyatabi Pro") { showsPro = true }
                }
            } footer: {
                Text("When data changes, back up at most once every 24 hours while the app can run. Keep the latest 7 backups from this device in Files → iCloud Drive → Nyatabi. System iCloud Backup remains available without Pro.")
            }
            .listRowBackground(Color.cardBackground)
            if !model.available {
                Section { Text("iCloud Drive is unavailable. Sign in to iCloud and enable iCloud Drive in Settings.") }
                    .listRowBackground(Color.cardBackground)
            }
            if let phase = model.phase {
                Section {
                    if let progress = model.progress { ProgressView(phase, value: progress) }
                    else if model.busy { ProgressView(phase) }
                    else { Label(phase, musubi: "icloud.and.arrow.up") }
                    if model.busy && !model.installing { Button("Cancel", role: .cancel) { model.cancel() } }
                    if model.waitingToUpload && !model.busy { Button("Check Upload") { model.refresh() } }
                }.listRowBackground(Color.cardBackground)
            }
            if let message = model.message {
                Section {
                    Text(message).foregroundStyle(.red).accessibilityIdentifier("backup-error")
                    Button("Try Again") { Task { await model.start() } }
                }.listRowBackground(Color.cardBackground)
            }
            if let update = AppMigrationCoordinator.shared.states.first(where: { $0.id == LegacyBackupMigration.live.id && $0.phase != .completed }) {
                Section {
                    Button { DataUpdatesViewController.open() } label: {
                        LabeledContent(DataUpdateText.title(update), value: DataUpdateText.status(update))
                    }
                }.listRowBackground(Color.cardBackground)
            }
            Section {
                if snapshots.isEmpty { Text("No iCloud backups found.").foregroundStyle(.secondary) }
                ForEach(snapshots) { item in
                    Button { selected = item } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            if let summary = item.summary {
                                Text(summary.createdAt, format: .dateTime.year().month().day().hour().minute()).font(.headline)
                                Text("\(summary.deviceName) · \(summary.byteCount.byteText)").font(.subheadline).foregroundStyle(.secondary)
                                Text("\(summary.ledgerCount) ledgers").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("Backup in iCloud").font(.headline)
                                Text("Download to view details").font(.subheadline).foregroundStyle(.secondary)
                            }
                            if let progress = item.progress, progress < 1 { ProgressView(value: progress).accessibilityLabel("Uploading backup") }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.disabled(model.busy)
                }
            } header: { Text("Backups") } footer: {
                Text("Backups include the ledgers, chats and photos on this device. iCloud provides their storage and security. They do not keep devices continuously in sync. Backups share files in the same folder: to move them by hand, copy the whole device folder.")
            }
            .listRowBackground(Color.cardBackground)
            LegacyBackupsSection(model: model, selected: $selected)
        }
        .settingsStyle()
        .task { await model.start() }
        .sheet(item: $selected) { item in
            NavigationStack {
                Form {
                    if let summary = item.summary { details(summary) }
                    Section {
                        Button("Download and Check Backup") { selected = nil; model.prepare(item) }
                            .disabled(!BillingModel.shared.isPro)
                        if item.kind == .snapshot {
                            Button("Delete Backup", role: .destructive) { selected = nil; deleting = item }
                        }
                    }
                }
                .navigationTitle("iCloud Backup")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { selected = nil } } }
            }
        }
        .sheet(item: Binding(get: { model.prepared }, set: { if $0 == nil && !model.installing { model.discardPrepared() } })) { prepared in
            NavigationStack {
                Form {
                    details(prepared.summary)
                    Section {
                        Text("Restoring replaces all data on this iPhone. A local protection copy is kept before the switch. Newer cloud changes, including deletions, will merge again when you reconnect.")
                        Button("Replace Local Data and Restore", role: .destructive) { model.restore() }
                            .disabled(model.busy)
                            .accessibilityIdentifier("backup-confirm-restore")
                    }
                }
                .navigationTitle("Restore Backup")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { model.discardPrepared() }.disabled(model.installing) } }
                .interactiveDismissDisabled(model.installing)
            }
        }
        .confirmationDialog("Delete this backup from iCloud?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete Backup", role: .destructive) { if let deleting { model.delete(deleting) }; deleting = nil }
        } message: { Text("This deletes only the backup file. Your current ledgers and chats stay on this device.") }
        .sheet(isPresented: $showsPro) { PaywallSheet(context: .backup) }
    }

    private func details(_ manifest: BackupSummary) -> some View {
        Section {
            LabeledContent("Created", value: manifest.createdAt.formatted())
            LabeledContent("Device", value: manifest.deviceName)
            LabeledContent("Size", value: manifest.byteCount.byteText)
            Text("\(manifest.ledgerCount) ledgers")
            Text("\(manifest.expenseCount) expenses")
            if manifest.missingCloudImages > 0 {
                Text("\(manifest.missingCloudImages) cloud photos are not included in this backup.")
            }
            if manifest.omittedFiles > 0 {
                Text("\(manifest.omittedFiles) unavailable or previously removed image files are not included.")
            }
        }
    }
}

final class BackupViewController: UIHostingController<BackupView> {
    init() {
        super.init(rootView: BackupView())
        title = String(localized: "iCloud Backup")
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }
}
