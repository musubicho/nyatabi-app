import GRDB

extension Migrations {
    // NULL is a photo the relay already has, including every photo saved before this migration.
    static func registerMessageImageUpload(_ migrator: inout DatabaseMigrator) {
        migrator.registerMigration("message-image-upload-v1") { db in
            try db.execute(sql: """
                ALTER TABLE messageImage ADD COLUMN uploadState TEXT;
                ALTER TABLE messageImage ADD COLUMN uploadError TEXT;
                """)
        }
    }
}
