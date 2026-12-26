import GRDB

extension Migrations {
    // The places the agent attached to a card by ref, by path in the card ("place", "plans/0/place"). Older apps ignore the column.
    static func registerResolvedPlaces(_ migrator: inout DatabaseMigrator) {
        migrator.registerMigration("message-resolved-places-v1") { db in
            try db.execute(sql: "ALTER TABLE message ADD COLUMN resolvedPlaces TEXT")
        }
        // Where the phone was when the message was sent, for name-only place searches; see RunLocation.
        migrator.registerMigration("agent-run-location-v1") { db in
            try db.execute(sql: """
                CREATE TABLE agentRunLocation (
                    runId INTEGER PRIMARY KEY NOT NULL REFERENCES agentRun(id) ON DELETE CASCADE,
                    latitude REAL NOT NULL,
                    longitude REAL NOT NULL,
                    accuracyM REAL NOT NULL,
                    capturedAt DATETIME NOT NULL
                )
                """)
        }
        // Table files sent with a chat message (MessageFiles). Older apps ignore the table.
        migrator.registerMigration("message-file-v1") { db in
            try db.execute(sql: """
                CREATE TABLE messageFile (
                    id INTEGER PRIMARY KEY NOT NULL,
                    messageId INTEGER NOT NULL REFERENCES message(id) ON DELETE CASCADE,
                    name TEXT NOT NULL,
                    kind TEXT NOT NULL,
                    byteCount INTEGER NOT NULL,
                    data BLOB NOT NULL,
                    preview TEXT NOT NULL,
                    createdAt DATETIME NOT NULL
                );
                CREATE INDEX messageFile_on_messageId ON messageFile(messageId);
                """)
        }
    }
}
