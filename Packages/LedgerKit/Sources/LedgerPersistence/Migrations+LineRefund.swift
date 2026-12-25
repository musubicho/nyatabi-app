import GRDB

extension Migrations {
    static func registerLineRefund(_ migrator: inout DatabaseMigrator) {
        migrator.registerMigration("expense-line-refund-v1") { db in
            try db.execute(sql: "ALTER TABLE expenseLine ADD COLUMN refundedAt DATETIME")
        }
    }
}
