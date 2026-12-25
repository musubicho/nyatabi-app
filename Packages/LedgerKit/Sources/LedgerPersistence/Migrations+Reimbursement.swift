import GRDB

extension Migrations {
    static func registerReimbursements(_ migrator: inout DatabaseMigrator) {
        migrator.registerMigration("expense-reimbursement-v1") { db in
            try db.execute(sql: """
                CREATE TABLE expenseReimbursement (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER NOT NULL REFERENCES ledger(id) ON DELETE RESTRICT, expenseId INTEGER NOT NULL REFERENCES expense(id) ON DELETE CASCADE, participantId INTEGER NOT NULL REFERENCES participant(id) ON DELETE CASCADE, amountMinor INTEGER NOT NULL, currency TEXT NOT NULL, createdAt DATETIME NOT NULL, updatedAt DATETIME NOT NULL, deletedAt DATETIME, version INTEGER NOT NULL, createdBy INTEGER NOT NULL, updatedBy INTEGER NOT NULL);
                CREATE INDEX expenseReimbursement_on_ledgerId ON expenseReimbursement(ledgerId);
                CREATE INDEX expenseReimbursement_on_expenseId ON expenseReimbursement(expenseId);
                """)
            for event in ["INSERT", "UPDATE", "DELETE"] {
                try db.execute(sql: "CREATE TRIGGER backup_expenseReimbursement_\(event) AFTER \(event) ON expenseReimbursement BEGIN UPDATE backupRevision SET revision = revision + 1 WHERE id = 1; END")
            }
        }
    }
}
