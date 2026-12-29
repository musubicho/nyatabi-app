import GRDB

extension Migrations {
    // What each direct operation the assistant ran returned, by its call (run and inner call id), so the same call run again
    // (a recovered turn reruns its script) answers from here instead of changing the data a second time. This device only.
    static func registerOperationRuns(_ migrator: inout DatabaseMigrator) {
        migrator.registerMigration("operation-run-v1") { db in
            try db.execute(sql: "CREATE TABLE operationRun (callId TEXT PRIMARY KEY NOT NULL, reply TEXT NOT NULL, createdAt DATETIME NOT NULL)")
        }
    }
}
