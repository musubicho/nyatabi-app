import Foundation
import GRDB
import LedgerDomain

public enum LedgerLifecycleError: Error, Equatable, Sendable, LocalizedError {
    case notFound

    public var errorDescription: String? { "找不到这个账本" }
}

extension LedgerStore {
    public func archiveLedger(id: UUID) throws {
        try updateLedger(id: id, deleted: false) { $0.archivedAt = Date() }
    }

    public func unarchiveLedger(id: UUID) throws {
        try updateLedger(id: id, deleted: false) { $0.archivedAt = nil }
    }

    public func deleteLedger(id: UUID) throws {
        try updateLedger(id: id, deleted: false) { $0.deletedAt = Date() }
    }

    public func restoreLedger(id: UUID) throws {
        try updateLedger(id: id, deleted: true) { $0.deletedAt = nil }
    }

    private func updateLedger(id: UUID, deleted: Bool, _ change: (inout Ledger) -> Void) throws {
        try syncWrite { db in
            guard var ledger = try Ledger.fetchOne(db, key: id.uuidString), (ledger.deletedAt != nil) == deleted else {
                throw LedgerLifecycleError.notFound
            }
            change(&ledger)
            ledger.updatedAt = Date()
            ledger.updatedBy = actorId
            ledger.version += 1
            try ledger.update(db)
            try SyncLog.touch(db, .ledger, id)
        }
    }
}
