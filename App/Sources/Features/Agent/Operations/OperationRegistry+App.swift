import Foundation
import LedgerDomain
import LedgerPersistence

// Operations that run app services rather than ledger data. They return at once; the service's own screen shows how it goes.
extension OperationRegistry {
    static let appOperations: [String: Operation] = [
        // App layer in the catalog (iCloud, not the ledger), but it needs no system UI, so it runs with the chat closed too. What would
        // stop the backup (Pro, iCloud, one already running) is checked first, so the row never says it started when it did not.
        "backup.now": Operation(layer: .data, run: { _, _ in
            let backup = BackupModel.shared
            do { try backup.authorize() } catch { throw OperationError.failed(error.localizedDescription) }
            guard !backup.busy, backup.pending == nil else { throw OperationError.nothingToDo("A backup is already running.") }
            backup.backUp()
            return OperationOutcome(summary: "Started an iCloud backup", line: String(localized: "iCloud backup started"))
        }),
    ]
}
