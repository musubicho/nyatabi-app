import GRDB

extension Migrations {
    static func registerPlanAlternatives(_ migrator: inout DatabaseMigrator) {
        migrator.registerMigration("plan-alternative-v1") { db in
            try db.execute(sql: """
                CREATE TABLE planAlternative (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER NOT NULL REFERENCES ledger(id) ON DELETE RESTRICT, planId INTEGER NOT NULL REFERENCES plan(id) ON DELETE CASCADE, kind TEXT NOT NULL, title TEXT NOT NULL, placeId INTEGER REFERENCES place(id) ON DELETE SET NULL, endPlaceId INTEGER REFERENCES place(id) ON DELETE SET NULL, startDate TEXT, startTime TEXT, endDate TEXT, endTime TEXT, timeZone TEXT, endTimeZone TEXT, confirmation TEXT, note TEXT, swappedAt DATETIME, swapReason TEXT, sortIndex INTEGER NOT NULL, createdAt DATETIME NOT NULL, updatedAt DATETIME NOT NULL, deletedAt DATETIME, version INTEGER NOT NULL, createdBy INTEGER NOT NULL, updatedBy INTEGER NOT NULL);
                CREATE INDEX planAlternative_on_ledgerId ON planAlternative(ledgerId);
                CREATE INDEX planAlternative_on_planId ON planAlternative(planId);
                """)
            for event in ["INSERT", "UPDATE", "DELETE"] {
                try db.execute(sql: "CREATE TRIGGER backup_planAlternative_\(event) AFTER \(event) ON planAlternative BEGIN UPDATE backupRevision SET revision = revision + 1 WHERE id = 1; END")
            }
        }
    }
}
