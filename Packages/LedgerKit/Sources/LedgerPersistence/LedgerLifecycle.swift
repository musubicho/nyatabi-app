import Foundation
import GRDB
import LedgerDomain

public enum LedgerLifecycleError: Error, Equatable, Sendable, LocalizedError {
    case notFound

    public var errorDescription: String? { String(localized: "It can't be found; it may have been deleted", bundle: .module) }
}

extension LedgerStore {
    public func hasLiveLedger() throws -> Bool {
        try writer.read { try Ledger.filter(Column("deletedAt") == nil).fetchCount($0) > 0 }
    }

    public func archiveLedger(id: EntityID) throws {
        try updateLedger(id: id, deleted: false, lifecycle: true) { $0.archivedAt = Date() }
    }

    public func unarchiveLedger(id: EntityID) throws {
        try updateLedger(id: id, deleted: false, lifecycle: true) { $0.archivedAt = nil }
    }

    public func deleteLedger(id: EntityID) throws {
        try updateLedger(id: id, deleted: false, lifecycle: true) { $0.deletedAt = Date() }
    }

    public func setLedgerDates(id: EntityID, startsOn: String?, endsOn: String?) throws {
        try Self.validateDates(startsOn, endsOn)
        try updateLedger(id: id, deleted: false) {
            $0.startsOn = startsOn
            $0.endsOn = endsOn
            if startsOn != nil, $0.timeZone == nil { $0.timeZone = TimeZone.current.identifier }
        }
    }

    public func setLedgerTimeZone(id: EntityID, timeZone: String) throws {
        guard TimeZone(identifier: timeZone) != nil else { throw PlanError.invalidTimeZone }
        try updateLedger(id: id, deleted: false) { $0.timeZone = timeZone }
    }

    public func setLedgerName(id: EntityID, name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LedgerInputError.emptyName }
        try updateLedger(id: id, deleted: false) { $0.name = name }
    }

    public func setLedgerCover(id: EntityID, cover: String) throws {
        guard LedgerCovers.all.contains(cover) else { return }
        try updateLedger(id: id, deleted: false) { $0.type = cover }
    }

    public func restoreLedger(id: EntityID) throws {
        try updateLedger(id: id, deleted: true, lifecycle: true) { $0.deletedAt = nil }
    }

    private func updateLedger(id: EntityID, deleted: Bool, lifecycle: Bool = false, _ change: (inout Ledger) -> Void) throws {
        try syncWrite(allowCompletedLedgerChange: lifecycle) { db in
            guard var ledger = try Ledger.fetchOne(db, key: id.description), (ledger.deletedAt != nil) == deleted else {
                throw LedgerLifecycleError.notFound
            }
            let wasActive = ledger.deletedAt == nil && ledger.archivedAt == nil
            change(&ledger)
            if !wasActive, ledger.deletedAt == nil, ledger.archivedAt == nil {
                try Self.requireLedgerSlot(db, creator: ledger.createdBy, now: clock())
            }
            ledger.updatedAt = Date()
            ledger.updatedBy = actorId
            ledger.version += 1
            try ledger.update(db)
            try SyncLog.touch(db, .ledger, id)
        }
    }
}
