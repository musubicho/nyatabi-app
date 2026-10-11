import Foundation
import GRDB
import LedgerDomain

extension Migrations {
    static func registerSyncMigrations(_ migrator: inout DatabaseMigrator) {
        migrator.registerMigration("sync-parked-v1") { db in
            try db.execute(sql: """
                CREATE TABLE syncParked (
                    actionId TEXT PRIMARY KEY NOT NULL,
                    ledgerId INTEGER NOT NULL,
                    entity TEXT NOT NULL,
                    entityId INTEGER NOT NULL,
                    actorId INTEGER NOT NULL,
                    serverSeq INTEGER,
                    payload TEXT NOT NULL,
                    reason TEXT NOT NULL CHECK (reason IN ('dependency','future','unsupported')),
                    appBuild TEXT NOT NULL,
                    parkedAt DATETIME NOT NULL
                );
                CREATE INDEX syncParked_ledger ON syncParked(ledgerId, reason);
                """)
        }
        migrator.registerMigration("exchange-rate-entity-v1") { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT r.*, l.settlementCurrency AS base FROM exchangeRate r JOIN ledger l ON l.id = r.ledgerId
                """)
            try db.execute(sql: """
                DROP TABLE exchangeRate;
                CREATE TABLE exchangeRate (
                    id INTEGER PRIMARY KEY NOT NULL,
                    ledgerId INTEGER NOT NULL REFERENCES ledger(id) ON DELETE CASCADE,
                    base TEXT NOT NULL,
                    currency TEXT NOT NULL,
                    rate TEXT NOT NULL,
                    source TEXT NOT NULL,
                    asOf TEXT,
                    updatedAt DATETIME NOT NULL
                );
                CREATE INDEX exchangeRate_on_ledgerId ON exchangeRate(ledgerId, base, currency);
                """)
            for row in rows {
                try db.execute(sql: "INSERT INTO exchangeRate (id, ledgerId, base, currency, rate, source, asOf, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                               arguments: [EntityID(), row["ledgerId"], row["base"], row["currency"], row["rate"], row["source"], row["asOf"], row["updatedAt"]])
            }
            let changed = try db.columns(in: "exchangeRate").map { "OLD.\($0.name) IS NOT NEW.\($0.name)" }.joined(separator: " OR ")
            for event in ["INSERT", "UPDATE", "DELETE"] {
                let condition = event == "UPDATE" ? " WHEN \(changed)" : ""
                try db.execute(sql: "CREATE TRIGGER backup_exchangeRate_\(event) AFTER \(event) ON exchangeRate\(condition) BEGIN UPDATE backupRevision SET revision = revision + 1 WHERE id = 1; END")
            }
        }
        migrator.registerMigration("ledger-role-v1") { db in
            try db.execute(sql: "ALTER TABLE syncLedger ADD COLUMN role TEXT NOT NULL DEFAULT 'owner'")
        }
    }
}
