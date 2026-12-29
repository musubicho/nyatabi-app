import Foundation
import LedgerDomain
import LedgerPersistence

// A ledger's lifecycle, as the ledger menu and the home row do it. Undo checks the ledger's version: a change made since (here or synced
// from a companion) keeps it as it is.
extension OperationRegistry {
    static let ledgerOperations: [String: Operation] = [
        "ledger.markDone": Operation(layer: .data, run: { _, context in
            let ledger = try context.ledger()
            guard ledger.archivedAt == nil else { throw OperationError.nothingToDo("“\(ledger.name)” is already done.") }
            try context.store.archiveLedger(id: ledger.id)
            return OperationOutcome(summary: "Marked \(ledger.name) as done", line: String(localized: "Marked “\(ledger.name)” as done"),
                                    undo: try versioned(context))
        }, undo: { record, context in
            try unchanged(record, context)
            try context.store.unarchiveLedger(id: try context.ledger().id)
        }),
        "ledger.delete": Operation(layer: .data, run: { _, context in
            let ledger = try context.ledger()
            try context.store.deleteLedger(id: ledger.id)
            return OperationOutcome(summary: "Deleted \(ledger.name)", line: String(localized: "Deleted “\(ledger.name)”"),
                                    undo: ["ledger": ledger.id.description])
        }, undo: { record, context in
            guard let id = (record["ledger"] as? String).flatMap(EntityID.init) else { throw OperationError.changedSince }
            try context.store.restoreLedger(id: id)
        }),
        "ledger.reopen": Operation(layer: .data, run: { _, context in
            let ledger = try context.ledger()
            guard ledger.archivedAt != nil else { throw OperationError.nothingToDo("“\(ledger.name)” is already open.") }
            try context.store.unarchiveLedger(id: ledger.id)
            return OperationOutcome(summary: "Reopened \(ledger.name)", line: String(localized: "Reopened “\(ledger.name)”"), undo: try versioned(context))
        }, undo: { record, context in
            try unchanged(record, context)
            try context.store.archiveLedger(id: try context.ledger().id)
        }),
    ]

    private static func versioned(_ context: OperationContext) throws -> [String: Any] {
        let ledger = try context.ledger()
        return ["ledger": ledger.id.description, "version": ledger.version]
    }

    private static func unchanged(_ record: [String: Any], _ context: OperationContext) throws {
        let ledger = try context.ledger()
        guard record["ledger"] as? String == ledger.id.description, (record["version"] as? NSNumber)?.int64Value == ledger.version else {
            throw OperationError.changedSince
        }
    }
}
