#if DEBUG
import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

// Simulators have no working iCloud Drive, so `-developer.sandbox YES -debug-open backup:<case>` fills the model with fixtures instead.
@MainActor
enum DebugBackupScreens {
    static let states: [(id: String, title: String)] = [
        ("backup:list", "Backups"), ("backup:uploading", "Uploading"), ("backup:failed", "Failed"), ("backup:empty", "Empty"),
        ("backup:point", "Backup Point"), ("backup:download", "Restore · Downloading"), ("backup:download-failed", "Restore · Download Failed"),
        ("backup:check", "Restore · Check"), ("backup:ready", "Restore · Ready"), ("backup:done", "Restore Done"),
    ]

    static func open(_ id: String, from debug: UIViewController) -> Bool {
        guard id.hasPrefix("backup:"), let navigation = debug.navigationController else { return false }
        let model = BackupModel.shared
        let own = UUID(), other = UUID()
        model.install = BackupInstall(deviceId: own, legacyDeviceId: nil)
        model.debugShow(available: true, busy: false)
        model.items = [
            item(device: own, hoursAgo: 0.2, ledgers: 5, expenses: 52),
            item(device: own, hoursAgo: 1, ledgers: 4, expenses: 48),
            item(device: own, hoursAgo: 2, ledgers: 5, expenses: 52),
            item(device: other, hoursAgo: 0.5, ledgers: 5, expenses: 52, name: "Other iPhone"),
            item(device: other, hoursAgo: 30, ledgers: 3, expenses: 20, name: "Other iPhone"),
        ]
        model.saved.success = model.items.first?.summary
        model.saved.success?.addedBytes = 3_000
        model.saved.libraryBytes = 397_000
        let point = model.items[3]
        switch id {
        case "backup:uploading":
            model.pending = BackupPending(library: "", snapshotId: UUID(), snapshotPath: nil, protected: [], awaiting: ["a", "b"], identity: "", account: nil,
                                          dataset: "", revision: 1, summary: nil, uploading: 3)
            model.progress = 1.0 / 3
            model.phase = "Uploading"
        case "backup:failed":
            model.message = BackupCloudError.missing.localizedDescription
        case "backup:empty":
            model.saved.success = nil
            model.items = []
        default: break
        }
        navigation.pushViewController(BackupViewController(), animated: false)
        switch id {
        case "backup:point": navigation.pushViewController(BackupPointViewController(item: point), animated: false)
        case "backup:download", "backup:check", "backup:ready", "backup:download-failed":
            navigation.pushViewController(BackupPointViewController(item: point), animated: false)
            model.restoreStep = id == "backup:download" || id == "backup:download-failed" ? .download : id == "backup:check" ? .check : .ready
            model.progress = id == "backup:download" ? 0.62 : nil
            model.restoreFailure = id == "backup:download-failed" ? BackupCloudError.missing.localizedDescription : nil
            if id == "backup:ready", let summary = point.summary {
                model.prepared = .init(url: FileManager.default.temporaryDirectory, summary: summary, ledgers: previews(), identity: "", account: nil)
            }
            if let top = navigation.topViewController { RestoreSheetViewController.present(item: point, from: top) }
        case "backup:done":
            RestoreDoneViewController.present(restored: 5, unclear: Array(previews().prefix(1)))
        default: break
        }
        return true
    }

    private static func item(device: UUID, hoursAgo: Double, ledgers: Int, expenses: Int, name: String = UIDevice.current.name) -> BackupModel.Item {
        let url = URL(filePath: "/debug/FileBackups/local/\(device.uuidString)/Snapshots/\(UUID().uuidString).json")
        let json: [String: Any] = [
            "id": UUID().uuidString, "createdAt": Date.now.addingTimeInterval(-hoursAgo * 3600).timeIntervalSinceReferenceDate,
            "deviceId": device.uuidString, "deviceName": name, "revision": 1, "byteCount": 2_100_000, "ledgerCount": ledgers,
            "expenseCount": expenses, "missingCloudImages": 0, "omittedFiles": 0, "mediaCount": 12,
        ]
        let summary = (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? JSONDecoder().decode(BackupSummary.self, from: $0) }
        return BackupModel.Item(url: url, kind: .snapshot, summary: summary)
    }

    private static func previews() -> [BackupLedgerPreview] {
        let ledgers = (try? AppServices.store.writer.read { try Ledger.filter(Column("deletedAt") == nil).fetchAll($0) }) ?? []
        return ledgers.map { ledger in
            let people = (try? AppServices.store.participants(ledgerId: ledger.id).count) ?? 0
            return BackupLedgerPreview(id: ledger.id, name: ledger.name, people: people, expenses: 0, completed: ledger.archivedAt != nil)
        }
    }
}
#endif
