import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import SwiftUI
import UIKit

struct DeveloperDataView: View {
    struct SharedLedger: Identifiable {
        var id: EntityID { sync.ledgerId }
        var sync: SyncLedger
        var name: String
        var pending: Int
    }

    var onExport: () -> Void
    var onResetSample: () -> Void
    @State private var confirmingReset = false
    @State private var counts: [(String, Int)] = []
    @State private var ledgers: [SharedLedger] = []
    @State private var storage = StorageSnapshot()
    @State private var rejected = 0
    @State private var clock = ""
    @State private var status = ""

    var body: some View {
        Form {
            Section {
                ForEach(counts, id: \.0) { table, count in
                    LabeledContent(table, value: "\(count)").monospacedDigit()
                }
                LabeledContent("File size", value: storage.usage.database.byteText)
                Button("Export Database…", action: onExport)
            } header: {
                Text("Database")
            } footer: {
                Text("Export shares a copy of the SQLite file.")
            }
            .listRowBackground(Color.cardBackground)
            if DeveloperMode.isSandbox {
                Section {
                    Button("Reset Sample Data…", role: .destructive) { confirmingReset = true }
                        .confirmationDialog("Wipe the sample data and write the sample ledgers again?", isPresented: $confirmingReset, titleVisibility: .visible) {
                            Button("Reset", role: .destructive) {
                                onResetSample()
                                readLocalState()
                            }
                        }
                        .accessibilityIdentifier("sample-reset")
                } footer: {
                    Text("Your real ledgers are not affected.")
                }
                .listRowBackground(Color.cardBackground)
            }
            Section("Sync") {
                LabeledContent("Status", value: status)
                LabeledContent("Token", value: AppServices.relay.hasToken ? "Registered" : "Not registered")
                LabeledContent("HLC", value: clock).font(.body.monospacedDigit())
                LabeledContent("Rejected actions", value: "\(rejected)")
                Button("Sync Now") {
                    Task {
                        await AppServices.sync.refresh()
                        try? await Task.sleep(for: .milliseconds(800))
                        await reload()
                    }
                }
            }
            .listRowBackground(Color.cardBackground)
            Section("Shared Ledgers") {
                ForEach(ledgers) { ledger in
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(ledger.name).font(.body.weight(.medium))
                        Text("\(ledger.sync.state.rawValue) · cursor \(ledger.sync.cursor) · pending \(ledger.pending)")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listRowBackground(Color.cardBackground)
            Section {
                LabeledContent("Receipt originals", value: storage.usage.receiptOriginals.byteText)
                LabeledContent("Photos on this iPhone", value: storage.usage.localPhotos.byteText)
                LabeledContent("Cloud photos", value: storage.usage.cloudPhotos.byteText)
                LabeledContent("AI context", value: storage.usage.contextCache.byteText)
            } header: {
                Text("Storage")
            } footer: {
                Text("Read-only. Clearing stays in Settings › Storage.")
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async {
        status = "\(await AppServices.sync.status)"
        storage = await StorageSnapshot.load()
        readLocalState()
    }

    private func readLocalState() {
        let store = AppServices.store
        counts = (try? DebugSeed.counts(store)) ?? []
        rejected = (try? store.rejectedActionCount()) ?? 0
        ledgers = ((try? store.syncLedgers()) ?? []).map { sync in
            let name = (try? store.writer.read { try Ledger.fetchOne($0, key: sync.ledgerId.description)?.name }) ?? nil
            return SharedLedger(sync: sync, name: name ?? sync.ledgerId.description,
                                pending: (try? store.pendingActions(ledgerId: sync.ledgerId, limit: 10_000).count) ?? 0)
        }
        clock = ((try? store.writer.read { db in
            try Row.fetchOne(db, sql: "SELECT physicalMs, counter FROM syncClock").map { "\($0["physicalMs"] as Int64)-\($0["counter"] as Int)" }
        }) ?? nil) ?? "—"
    }
}

final class DeveloperDataViewController: UIHostingController<DeveloperDataView> {
    init() {
        super.init(rootView: DeveloperDataView(onExport: {}, onResetSample: {}))
        title = "Data"
        navigationItem.largeTitleDisplayMode = .never
        rootView = DeveloperDataView { [weak self] in
            self?.exportDatabase()
        } onResetSample: {
            guard DeveloperMode.isSandbox else { return }
            do {
                try DebugSeed.reset(AppServices.store)
            } catch {
                Toast.show(error.localizedDescription, style: .failure)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func exportDatabase() {
        let url = FileManager.default.temporaryDirectory.appending(path: "musubicho-\(Int(Date().timeIntervalSince1970)).sqlite")
        do {
            try AppServices.store.writer.backup(to: DatabaseQueue(path: url.path))
        } catch {
            return Toast.show(error.localizedDescription, style: .failure)
        }
        let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        share.popoverPresentationController?.sourceView = view
        present(share, animated: true)
    }
}
