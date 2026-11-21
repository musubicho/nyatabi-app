import Foundation
import GRDB
import LedgerDomain

extension FootprintStore {
    static func migrateOutings(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE manualSession_new (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER, startsAt DOUBLE NOT NULL, endsAt DOUBLE);
            INSERT INTO manualSession_new (id, ledgerId, startsAt, endsAt) SELECT id, ledgerId, startsAt, endsAt FROM manualSession;
            DROP TABLE manualSession;
            ALTER TABLE manualSession_new RENAME TO manualSession;
            """)
    }

    @discardableResult
    public func startOuting(at date: Date) throws -> ManualSession {
        try writer.write { db in
            if let open = try Self.sessions(db, "WHERE ledgerId IS NULL AND endsAt IS NULL", []).last { return open }
            let session = ManualSession(id: EntityID(), ledgerId: nil, startsAt: date, endsAt: nil)
            try db.execute(sql: "INSERT INTO manualSession (id, ledgerId, startsAt) VALUES (?, NULL, ?)",
                           arguments: [session.id.rawValue, date.timeIntervalSince1970])
            return session
        }
    }

    public func endOuting(id: EntityID, at date: Date) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE manualSession SET endsAt = ? WHERE id = ? AND ledgerId IS NULL AND endsAt IS NULL",
                           arguments: [date.timeIntervalSince1970, id.rawValue])
        }
    }
}
