import Foundation
import GRDB
import LedgerDomain

public enum BillingAccessError: Error, Equatable, Sendable, LocalizedError {
    case ledgerLimit, ledgerCompleted

    public var errorDescription: String? {
        switch self {
        case .ledgerLimit: String(localized: "The free plan supports 2 active ledgers you created. Mark one as done, or upgrade to Pro to continue.", bundle: .module)
        case .ledgerCompleted: String(localized: "This ledger is done and read-only. Reopen it to make changes.", bundle: .module)
        }
    }
}

extension LedgerStore {
    public static let freeLedgerLimit = 2

    public func setBillingAccess(proExpiresAt: Date?, lifetime: Bool = false) throws {
        try writer.write { try $0.execute(sql: "UPDATE billingAccess SET proExpiresAt = ?, lifetime = ? WHERE id = 1", arguments: [proExpiresAt, lifetime]) }
    }

    public func setBillingActors(_ ids: [EntityID]) throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM billingActor")
            for id in Set(ids + [actorId]) {
                try db.execute(sql: "INSERT INTO billingActor (actorId) VALUES (?)", arguments: [id.description])
            }
        }
    }

    public func hasProAccess() throws -> Bool {
        try writer.read { try Self.hasProAccess($0, now: clock()) }
    }

    public func ownedActiveLedgers() throws -> [Ledger] {
        try writer.read { db in
            try Ledger.fetchAll(db, sql: """
                SELECT * FROM ledger WHERE deletedAt IS NULL AND archivedAt IS NULL
                AND createdBy IN (SELECT actorId FROM billingActor) ORDER BY createdAt DESC
                """)
        }
    }

    public func requireLedgerSlot() throws {
        try writer.read { try Self.requireLedgerSlot($0, creator: actorId, now: clock()) }
    }

    static func hasProAccess(_ db: Database, now: Date) throws -> Bool {
        guard let row = try Row.fetchOne(db, sql: "SELECT proExpiresAt, lifetime FROM billingAccess WHERE id = 1") else { return false }
        let expiresAt: Date? = row["proExpiresAt"]
        return row["lifetime"] || (expiresAt ?? .distantPast) > now
    }

    static func requireLedgerSlot(_ db: Database, creator: EntityID, now: Date = Date()) throws {
        guard try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM billingActor WHERE actorId = ?)", arguments: [creator.description]) == true,
              try !hasProAccess(db, now: now) else { return }
        let count = try Int.fetchOne(db, sql: """
            SELECT COUNT(*) FROM ledger WHERE deletedAt IS NULL AND archivedAt IS NULL
            AND createdBy IN (SELECT actorId FROM billingActor)
            """) ?? 0
        guard count < freeLedgerLimit else { throw BillingAccessError.ledgerLimit }
    }

    static func requireOpenLedgerForNewEntry(_ db: Database, ledgerId: EntityID) throws {
        guard let ledger = try Ledger.fetchOne(db, key: ledgerId.description), ledger.deletedAt == nil else { throw LedgerLifecycleError.notFound }
        guard ledger.archivedAt == nil else { throw BillingAccessError.ledgerCompleted }
    }
}
