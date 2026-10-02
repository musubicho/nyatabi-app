import Foundation
import GRDB
import LedgerDomain

public enum BillingAccessError: Error, Equatable, Sendable, LocalizedError {
    case ledgerLimit, ledgerCompleted

    public var errorDescription: String? {
        switch self {
        case .ledgerLimit: "免费版支持 2 本进行中的自建账本。完成一本账本，或升级 Pro 后继续。"
        case .ledgerCompleted: "这本账本已完成。重新打开后可以新增消费和行程，已有记录仍可修改和结算。"
        }
    }
}

extension LedgerStore {
    public static let freeLedgerLimit = 2

    public func setBillingAccess(proExpiresAt: Date?) throws {
        try writer.write { try $0.execute(sql: "UPDATE billingAccess SET proExpiresAt = ? WHERE id = 1", arguments: [proExpiresAt]) }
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
        (try Date.fetchOne(db, sql: "SELECT proExpiresAt FROM billingAccess WHERE id = 1")).map { $0 > now } ?? false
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
