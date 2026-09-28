import GRDB

enum Migrations {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "ledger") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("type", .text).notNull()
                t.column("defaultCurrency", .text).notNull()
                audit(t)
            }
            try db.create(table: "participant") { t in
                t.primaryKey("id", .text)
                t.belongsTo("ledger", onDelete: .restrict).notNull()
                t.column("name", .text).notNull()
                audit(t)
            }
            try db.create(table: "member") { t in
                t.primaryKey("id", .text)
                t.belongsTo("ledger", onDelete: .restrict).notNull()
                t.belongsTo("participant", onDelete: .restrict).notNull()
                t.column("actorId", .text).notNull()
                t.column("role", .text).notNull()
                audit(t)
                t.uniqueKey(["ledgerId", "actorId"])
            }
            try db.create(table: "expense") { t in
                t.primaryKey("id", .text)
                t.belongsTo("ledger", onDelete: .restrict).notNull()
                t.column("merchant", .text).notNull()
                t.column("note", .text)
                t.column("category", .text)
                t.column("occurredAt", .datetime).notNull()
                t.column("timeZone", .text).notNull()
                t.column("currency", .text).notNull()
                t.column("latitude", .double)
                t.column("longitude", .double)
                t.column("horizontalAccuracy", .double)
                t.column("locationSource", .text)
                t.column("source", .text).notNull()
                audit(t)
            }
            try db.create(table: "expenseLine") { t in
                t.primaryKey("id", .text)
                t.belongsTo("expense", onDelete: .cascade).notNull()
                t.column("kind", .text).notNull()
                t.column("name", .text).notNull()
                t.column("quantity", .integer).notNull()
                t.column("unitMinor", .integer)
                t.column("amountMinor", .integer).notNull()
                t.column("splitRule", .text).notNull()
                t.column("sortOrder", .integer).notNull()
            }
            try db.create(table: "lineConsumer") { t in
                t.column("lineId", .text).notNull().references("expenseLine", onDelete: .cascade)
                t.belongsTo("participant", onDelete: .restrict).notNull()
                t.column("weight", .integer).notNull().defaults(to: 1)
                t.column("exactMinor", .integer)
                t.primaryKey(["lineId", "participantId"])
            }
            try db.create(table: "expensePayment") { t in
                t.belongsTo("expense", onDelete: .cascade).notNull()
                t.belongsTo("participant", onDelete: .restrict).notNull()
                t.column("amountMinor", .integer).notNull().check { $0 > 0 }
                t.column("method", .text)
                t.primaryKey(["expenseId", "participantId"])
            }
            try db.create(table: "transfer") { t in
                t.primaryKey("id", .text)
                t.belongsTo("ledger", onDelete: .restrict).notNull()
                t.column("fromParticipantId", .text).notNull().references("participant", onDelete: .restrict)
                t.column("toParticipantId", .text).notNull().references("participant", onDelete: .restrict)
                t.column("currency", .text).notNull()
                t.column("amountMinor", .integer).notNull().check { $0 > 0 }
                t.column("settlesCurrency", .text).notNull()
                t.column("settlesMinor", .integer).notNull().check { $0 > 0 }
                t.column("method", .text)
                t.column("externalRef", .text)
                t.column("occurredAt", .datetime).notNull()
                t.column("kind", .text).notNull()
                t.column("note", .text)
                audit(t)
            }
            try db.create(table: "journalTx") { t in
                t.primaryKey("id", .text)
                t.belongsTo("ledger", onDelete: .restrict).notNull()
                t.column("sourceType", .text).notNull()
                t.column("sourceId", .text).notNull()
                t.column("occurredAt", .datetime).notNull()
                t.column("reversesTxId", .text).references("journalTx", onDelete: .restrict)
            }
            try db.create(table: "journalEntry") { t in
                t.primaryKey("id", .text)
                t.column("txId", .text).notNull().references("journalTx", onDelete: .cascade)
                t.belongsTo("participant", onDelete: .restrict).notNull()
                t.column("currency", .text).notNull()
                t.column("amountMinor", .integer).notNull()
                t.column("lineId", .text).references("expenseLine", onDelete: .cascade)
            }
            try db.create(indexOn: "journalEntry", columns: ["participantId", "currency"])
            try db.create(indexOn: "expense", columns: ["ledgerId", "occurredAt"])
        }
        migrator.registerMigration("v2") { db in
            try db.create(table: "conversation") { t in
                t.primaryKey("id", .text)
                t.belongsTo("ledger", onDelete: .cascade).notNull()
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(table: "message") { t in
                t.primaryKey("id", .text)
                t.belongsTo("conversation", onDelete: .cascade).notNull()
                t.column("role", .text).notNull()
                t.column("text", .text).notNull()
                t.column("status", .text).notNull()
                t.column("error", .text)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
            }
            try db.create(indexOn: "message", columns: ["conversationId", "createdAt"])
        }
        migrator.registerMigration("v3") { db in
            try db.alter(table: "ledger") { t in
                t.add(column: "settlementCurrency", .text).notNull().defaults(to: "")
            }
            try db.execute(sql: "UPDATE ledger SET settlementCurrency = defaultCurrency")
            try db.create(table: "exchangeRate") { t in
                t.belongsTo("ledger", onDelete: .cascade).notNull()
                t.column("currency", .text).notNull()
                t.column("rate", .text).notNull()
                t.column("source", .text).notNull()
                t.column("asOf", .text)
                t.column("updatedAt", .datetime).notNull()
                t.primaryKey(["ledgerId", "currency"])
            }
        }
        migrator.registerMigration("v4") { db in
            try db.alter(table: "message") { t in
                t.add(column: "kind", .text).notNull().defaults(to: "text")
                t.add(column: "payload", .text)
                t.add(column: "proposalState", .text)
                t.add(column: "expenseId", .text).references("expense", onDelete: .setNull)
            }
        }
        migrator.registerMigration("v5") { db in
            try db.execute(sql: """
                ALTER TABLE conversation ADD COLUMN agentHistoryVersion INTEGER NOT NULL DEFAULT 0;
                CREATE TABLE agentRun (
                    id TEXT PRIMARY KEY NOT NULL,
                    conversationId TEXT NOT NULL REFERENCES conversation(id) ON DELETE CASCADE,
                    userMessageId TEXT NOT NULL REFERENCES message(id),
                    status TEXT NOT NULL CHECK (status IN ('running','complete','failed','aborted','interrupted')),
                    error TEXT,
                    createdAt DATETIME NOT NULL,
                    updatedAt DATETIME NOT NULL
                );
                CREATE UNIQUE INDEX agentRun_active ON agentRun(conversationId) WHERE status = 'running';
                CREATE TABLE agentTranscript (
                    conversationId TEXT NOT NULL REFERENCES conversation(id) ON DELETE CASCADE,
                    id TEXT NOT NULL,
                    sequence INTEGER NOT NULL,
                    runId TEXT REFERENCES agentRun(id),
                    sourceMessageId TEXT,
                    formatVersion INTEGER NOT NULL DEFAULT 1,
                    payload TEXT NOT NULL,
                    PRIMARY KEY (conversationId, id),
                    UNIQUE (conversationId, sequence)
                );
                CREATE TABLE agentToolExecution (
                    conversationId TEXT NOT NULL,
                    assistantMessageId TEXT NOT NULL,
                    toolCallId TEXT NOT NULL,
                    name TEXT NOT NULL,
                    arguments TEXT NOT NULL,
                    result TEXT NOT NULL,
                    proposalId TEXT REFERENCES message(id),
                    completedAt DATETIME NOT NULL,
                    PRIMARY KEY (conversationId, assistantMessageId, toolCallId),
                    FOREIGN KEY (conversationId, assistantMessageId) REFERENCES agentTranscript(conversationId, id) ON DELETE CASCADE
                );
                ALTER TABLE message ADD COLUMN agentRunId TEXT REFERENCES agentRun(id);
                ALTER TABLE message ADD COLUMN agentMessageId TEXT;
                CREATE UNIQUE INDEX message_agent ON message(conversationId, agentMessageId);
                """)
        }
        migrator.registerMigration("v6") { db in
            try db.create(table: "place") { t in
                t.primaryKey("id", .text)
                t.belongsTo("ledger", onDelete: .cascade).notNull()
                t.column("name", .text).notNull()
                t.column("branch", .text)
                t.column("address", .text)
                t.column("phone", .text)
                t.column("category", .text)
                t.column("latitude", .double).notNull()
                t.column("longitude", .double).notNull()
                t.column("provider", .text).notNull()
                t.column("providerId", .text)
                t.column("createdAt", .datetime).notNull()
                t.column("updatedAt", .datetime).notNull()
                t.uniqueKey(["ledgerId", "provider", "providerId"])
            }
            try db.alter(table: "expense") { t in
                t.add(column: "placeId", .text).references("place", onDelete: .setNull)
                t.add(column: "placeQuery", .text)
            }
        }
        migrator.registerMigration("v7") { db in
            try db.alter(table: "expense") { t in
                t.add(column: "endsAt", .datetime)
                t.add(column: "originalCurrency", .text)
                t.add(column: "originalMinor", .integer)
            }
        }
        migrator.registerMigration("v8") { db in
            try db.create(table: "messageImage") { t in
                t.primaryKey("id", .text)
                t.belongsTo("message", onDelete: .cascade).notNull()
                t.column("mimeType", .text).notNull()
                t.column("data", .blob).notNull()
                t.column("createdAt", .datetime).notNull()
            }
        }
        migrator.registerMigration("v9") { db in
            try db.alter(table: "ledger") { t in
                t.add(column: "archivedAt", .datetime)
            }
        }
        migrator.registerMigration("v10") { db in
            try mergeDuplicateLedgerConversations(db)
            try db.execute(sql: """
                CREATE TABLE conversation_new (
                    id TEXT PRIMARY KEY NOT NULL,
                    ledgerId TEXT REFERENCES ledger(id) ON DELETE CASCADE,
                    scope TEXT NOT NULL CHECK (scope IN ('home', 'ledger')),
                    referenceConversationId TEXT REFERENCES conversation(id) ON DELETE SET NULL,
                    referenceUntil DATETIME,
                    agentHistoryVersion INTEGER NOT NULL DEFAULT 0,
                    createdAt DATETIME NOT NULL,
                    updatedAt DATETIME NOT NULL,
                    CHECK ((scope = 'ledger') = (ledgerId IS NOT NULL))
                );
                INSERT INTO conversation_new (id, ledgerId, scope, agentHistoryVersion, createdAt, updatedAt)
                    SELECT id, ledgerId, 'ledger', agentHistoryVersion, createdAt, updatedAt FROM conversation;
                DROP TABLE conversation;
                ALTER TABLE conversation_new RENAME TO conversation;
                CREATE INDEX conversation_on_ledgerId ON conversation(ledgerId);
                CREATE UNIQUE INDEX conversation_home ON conversation(scope) WHERE scope = 'home';
                CREATE UNIQUE INDEX conversation_ledger ON conversation(ledgerId) WHERE scope = 'ledger';
                ALTER TABLE message ADD COLUMN targetLedgerId TEXT REFERENCES ledger(id) ON DELETE SET NULL;
                ALTER TABLE ledger ADD COLUMN note TEXT;
                ALTER TABLE ledger ADD COLUMN startsOn TEXT;
                ALTER TABLE ledger ADD COLUMN endsOn TEXT;
                CREATE TABLE profile (
                    actorId TEXT PRIMARY KEY NOT NULL,
                    displayName TEXT NOT NULL,
                    updatedAt DATETIME NOT NULL
                );
                """)
        }
        migrator.registerMigration("v11") { db in
            try db.execute(sql: """
                CREATE TABLE receipt (
                    id TEXT PRIMARY KEY NOT NULL,
                    ledgerId TEXT NOT NULL REFERENCES ledger(id),
                    createdAt DATETIME NOT NULL,
                    expenseId TEXT REFERENCES expense(id)
                );
                CREATE TABLE receiptInput (
                    messageId TEXT PRIMARY KEY NOT NULL REFERENCES message(id),
                    receiptId TEXT NOT NULL REFERENCES receipt(id)
                );
                """)
        }
        migrator.registerMigration("v12") { db in
            try db.execute(sql: """
                CREATE TABLE contextSession (
                    id TEXT PRIMARY KEY NOT NULL,
                    conversationId TEXT NOT NULL REFERENCES conversation(id) ON DELETE CASCADE,
                    configurationKey TEXT NOT NULL,
                    systemPrompt TEXT NOT NULL,
                    createdAt DATETIME NOT NULL
                );
                CREATE INDEX contextSession_conversation ON contextSession(conversationId);
                CREATE TABLE contextRequest (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    sessionId TEXT NOT NULL REFERENCES contextSession(id) ON DELETE CASCADE,
                    runId TEXT NOT NULL REFERENCES agentRun(id) ON DELETE CASCADE,
                    boundary TEXT NOT NULL,
                    snapshot TEXT NOT NULL,
                    contributions TEXT NOT NULL,
                    createdAt DATETIME NOT NULL,
                    UNIQUE(runId, boundary)
                );
                """)
        }
        migrator.registerMigration("v13") { db in
            try db.execute(sql: """
                CREATE TABLE agentMemory (
                    id TEXT NOT NULL,
                    version INTEGER NOT NULL,
                    actorId TEXT NOT NULL,
                    ledgerId TEXT REFERENCES ledger(id),
                    key TEXT NOT NULL,
                    text TEXT NOT NULL,
                    evidence TEXT NOT NULL,
                    deleted BOOLEAN NOT NULL,
                    sourceMessageId TEXT REFERENCES message(id),
                    sourceSessionId TEXT REFERENCES contextSession(id),
                    sourceCreatedAt DATETIME NOT NULL,
                    createdAt DATETIME NOT NULL,
                    PRIMARY KEY(id, version)
                );
                CREATE INDEX agentMemory_scope ON agentMemory(actorId,ledgerId);
                CREATE TABLE memoryExtraction (
                    runId TEXT PRIMARY KEY NOT NULL REFERENCES agentRun(id),
                    actorId TEXT NOT NULL,
                    sourceMessageId TEXT NOT NULL UNIQUE REFERENCES message(id),
                    sourceSessionId TEXT NOT NULL REFERENCES contextSession(id),
                    status TEXT NOT NULL DEFAULT 'pending',
                    attempts INTEGER NOT NULL DEFAULT 0,
                    error TEXT
                );
                """)
        }
        migrator.registerMigration("v14") { db in
            try db.execute(sql: """
                ALTER TABLE contextSession ADD COLUMN coveredSequence INTEGER NOT NULL DEFAULT 0;
                ALTER TABLE contextSession ADD COLUMN summary TEXT NOT NULL DEFAULT '';
                """)
        }
        migrator.registerMigration("v15") { db in
            try db.execute(sql: """
                CREATE TABLE action (
                    id TEXT PRIMARY KEY NOT NULL,
                    ledgerId TEXT NOT NULL,
                    entity TEXT NOT NULL,
                    entityId TEXT NOT NULL,
                    payload TEXT NOT NULL,
                    actorId TEXT NOT NULL,
                    serverSeq INTEGER
                );
                CREATE INDEX action_entity ON action(entity, entityId, id);
                CREATE INDEX action_ledgerSeq ON action(ledgerId, serverSeq);
                CREATE TABLE syncClock (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    physicalMs INTEGER NOT NULL,
                    counter INTEGER NOT NULL
                );
                CREATE TABLE place_new (
                    id TEXT PRIMARY KEY NOT NULL,
                    ledgerId TEXT NOT NULL REFERENCES ledger(id) ON DELETE CASCADE,
                    name TEXT NOT NULL,
                    branch TEXT,
                    address TEXT,
                    phone TEXT,
                    category TEXT,
                    latitude DOUBLE NOT NULL,
                    longitude DOUBLE NOT NULL,
                    provider TEXT NOT NULL,
                    providerId TEXT,
                    createdAt DATETIME NOT NULL,
                    updatedAt DATETIME NOT NULL
                );
                INSERT INTO place_new SELECT id, ledgerId, name, branch, address, phone, category, latitude, longitude, provider, providerId, createdAt, updatedAt FROM place;
                DROP TABLE place;
                ALTER TABLE place_new RENAME TO place;
                CREATE INDEX place_ledgerProvider ON place(ledgerId, provider, providerId);
                """)
        }
        migrator.registerMigration("v16") { db in
            try db.execute(sql: """
                CREATE TABLE syncLedger (
                    ledgerId TEXT PRIMARY KEY NOT NULL,
                    cursor INTEGER NOT NULL DEFAULT 0,
                    state TEXT NOT NULL,
                    sharedAt DATETIME NOT NULL
                );
                """)
        }
        return migrator
    }

    private static func mergeDuplicateLedgerConversations(_ db: Database) throws {
        let duplicated = try String.fetchAll(db, sql: "SELECT ledgerId FROM conversation GROUP BY ledgerId HAVING COUNT(*) > 1")
        for ledgerId in duplicated {
            let ids = try String.fetchAll(db, sql: "SELECT id FROM conversation WHERE ledgerId = ? ORDER BY createdAt DESC, id DESC", arguments: [ledgerId])
            guard let keep = ids.first else { continue }
            let merged = Array(ids.dropFirst())
            try db.execute(sql: "DELETE FROM agentToolExecution WHERE conversationId IN (\(databaseQuestionMarks(count: ids.count)))", arguments: StatementArguments(ids))
            try db.execute(sql: "DELETE FROM agentTranscript WHERE conversationId IN (\(databaseQuestionMarks(count: ids.count)))", arguments: StatementArguments(ids))
            try db.execute(sql: "UPDATE message SET conversationId = ?, agentMessageId = NULL WHERE conversationId IN (\(databaseQuestionMarks(count: ids.count)))", arguments: StatementArguments([keep] + ids))
            try db.execute(sql: "UPDATE agentRun SET status = 'interrupted' WHERE status = 'running' AND conversationId IN (\(databaseQuestionMarks(count: merged.count)))", arguments: StatementArguments(merged))
            try db.execute(sql: "UPDATE agentRun SET conversationId = ? WHERE conversationId IN (\(databaseQuestionMarks(count: merged.count)))", arguments: StatementArguments([keep] + merged))
            try db.execute(sql: "UPDATE conversation SET agentHistoryVersion = 0 WHERE id = ?", arguments: [keep])
            try db.execute(sql: "DELETE FROM conversation WHERE id IN (\(databaseQuestionMarks(count: merged.count)))", arguments: StatementArguments(merged))
        }
    }

    private static func audit(_ t: TableDefinition) {
        t.column("createdAt", .datetime).notNull()
        t.column("updatedAt", .datetime).notNull()
        t.column("deletedAt", .datetime)
        t.column("version", .integer).notNull()
        t.column("createdBy", .text).notNull()
        t.column("updatedBy", .text).notNull()
    }
}
