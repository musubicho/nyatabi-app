import Foundation
import GRDB
import LedgerDomain

enum Migrations {
    static let legacyIdentifiers = Set((1...16).map { "v\($0)" })

    static func migrator(attachmentDirectory: URL, receiptDirectory: URL? = nil, blobDirectory: URL? = nil) -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("entity-id-v1") { db in
            try db.execute(sql: """
                CREATE TABLE ledger (id INTEGER PRIMARY KEY NOT NULL, name TEXT NOT NULL, type TEXT NOT NULL, defaultCurrency TEXT NOT NULL, createdAt DATETIME NOT NULL, updatedAt DATETIME NOT NULL, deletedAt DATETIME, version INTEGER NOT NULL, createdBy INTEGER NOT NULL, updatedBy INTEGER NOT NULL, settlementCurrency TEXT NOT NULL DEFAULT '', archivedAt DATETIME, note TEXT, startsOn TEXT, endsOn TEXT);
                CREATE TABLE participant (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER NOT NULL REFERENCES ledger(id) ON DELETE RESTRICT, name TEXT NOT NULL, createdAt DATETIME NOT NULL, updatedAt DATETIME NOT NULL, deletedAt DATETIME, version INTEGER NOT NULL, createdBy INTEGER NOT NULL, updatedBy INTEGER NOT NULL);
                CREATE INDEX participant_on_ledgerId ON participant(ledgerId);
                CREATE TABLE member (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER NOT NULL REFERENCES ledger(id) ON DELETE RESTRICT, participantId INTEGER NOT NULL REFERENCES participant(id) ON DELETE RESTRICT, actorId INTEGER NOT NULL, role TEXT NOT NULL, createdAt DATETIME NOT NULL, updatedAt DATETIME NOT NULL, deletedAt DATETIME, version INTEGER NOT NULL, createdBy INTEGER NOT NULL, updatedBy INTEGER NOT NULL, UNIQUE (ledgerId, actorId));
                CREATE INDEX member_on_ledgerId ON member(ledgerId);
                CREATE INDEX member_on_participantId ON member(participantId);
                CREATE TABLE expense (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER NOT NULL REFERENCES ledger(id) ON DELETE RESTRICT, merchant TEXT NOT NULL, note TEXT, category TEXT, occurredAt DATETIME NOT NULL, timeZone TEXT NOT NULL, currency TEXT NOT NULL, latitude DOUBLE, longitude DOUBLE, horizontalAccuracy DOUBLE, locationSource TEXT, source TEXT NOT NULL, createdAt DATETIME NOT NULL, updatedAt DATETIME NOT NULL, deletedAt DATETIME, version INTEGER NOT NULL, createdBy INTEGER NOT NULL, updatedBy INTEGER NOT NULL, placeId INTEGER REFERENCES place(id) ON DELETE SET NULL, placeQuery TEXT, endsAt DATETIME, originalCurrency TEXT, originalMinor INTEGER);
                CREATE INDEX expense_on_ledgerId ON expense(ledgerId);
                CREATE TABLE expenseLine (id INTEGER PRIMARY KEY NOT NULL, expenseId INTEGER NOT NULL REFERENCES expense(id) ON DELETE CASCADE, kind TEXT NOT NULL, name TEXT NOT NULL, quantity INTEGER NOT NULL, unitMinor INTEGER, amountMinor INTEGER NOT NULL, splitRule TEXT NOT NULL, sortOrder INTEGER NOT NULL);
                CREATE INDEX expenseLine_on_expenseId ON expenseLine(expenseId);
                CREATE TABLE lineConsumer (lineId INTEGER NOT NULL REFERENCES expenseLine(id) ON DELETE CASCADE, participantId INTEGER NOT NULL REFERENCES participant(id) ON DELETE RESTRICT, weight INTEGER NOT NULL DEFAULT 1, exactMinor INTEGER, PRIMARY KEY (lineId, participantId));
                CREATE INDEX lineConsumer_on_participantId ON lineConsumer(participantId);
                CREATE TABLE expensePayment (expenseId INTEGER NOT NULL REFERENCES expense(id) ON DELETE CASCADE, participantId INTEGER NOT NULL REFERENCES participant(id) ON DELETE RESTRICT, amountMinor INTEGER NOT NULL CHECK (amountMinor > 0), method TEXT, PRIMARY KEY (expenseId, participantId));
                CREATE INDEX expensePayment_on_expenseId ON expensePayment(expenseId);
                CREATE INDEX expensePayment_on_participantId ON expensePayment(participantId);
                CREATE TABLE transfer (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER NOT NULL REFERENCES ledger(id) ON DELETE RESTRICT, fromParticipantId INTEGER NOT NULL REFERENCES participant(id) ON DELETE RESTRICT, toParticipantId INTEGER NOT NULL REFERENCES participant(id) ON DELETE RESTRICT, currency TEXT NOT NULL, amountMinor INTEGER NOT NULL CHECK (amountMinor > 0), settlesCurrency TEXT NOT NULL, settlesMinor INTEGER NOT NULL CHECK (settlesMinor > 0), method TEXT, externalRef TEXT, occurredAt DATETIME NOT NULL, kind TEXT NOT NULL, note TEXT, createdAt DATETIME NOT NULL, updatedAt DATETIME NOT NULL, deletedAt DATETIME, version INTEGER NOT NULL, createdBy INTEGER NOT NULL, updatedBy INTEGER NOT NULL);
                CREATE INDEX transfer_on_ledgerId ON transfer(ledgerId);
                CREATE TABLE journalTx (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER NOT NULL REFERENCES ledger(id) ON DELETE RESTRICT, sourceType TEXT NOT NULL, sourceId INTEGER NOT NULL, occurredAt DATETIME NOT NULL, reversesTxId INTEGER REFERENCES journalTx(id) ON DELETE RESTRICT);
                CREATE INDEX journalTx_on_ledgerId ON journalTx(ledgerId);
                CREATE TABLE journalEntry (id INTEGER PRIMARY KEY NOT NULL, txId INTEGER NOT NULL REFERENCES journalTx(id) ON DELETE CASCADE, participantId INTEGER NOT NULL REFERENCES participant(id) ON DELETE RESTRICT, currency TEXT NOT NULL, amountMinor INTEGER NOT NULL, lineId INTEGER REFERENCES expenseLine(id) ON DELETE CASCADE);
                CREATE INDEX journalEntry_on_participantId ON journalEntry(participantId);
                CREATE INDEX index_journalEntry_on_participantId_currency ON journalEntry(participantId, currency);
                CREATE INDEX index_expense_on_ledgerId_occurredAt ON expense(ledgerId, occurredAt);
                CREATE TABLE message (id INTEGER PRIMARY KEY NOT NULL, conversationId INTEGER NOT NULL REFERENCES conversation(id) ON DELETE CASCADE, role TEXT NOT NULL, text TEXT NOT NULL, status TEXT NOT NULL, error TEXT, createdAt DATETIME NOT NULL, updatedAt DATETIME NOT NULL, kind TEXT NOT NULL DEFAULT 'text', payload TEXT, proposalState TEXT, expenseId INTEGER REFERENCES expense(id) ON DELETE SET NULL, agentRunId INTEGER REFERENCES agentRun(id), agentMessageId TEXT, targetLedgerId INTEGER REFERENCES ledger(id) ON DELETE SET NULL);
                CREATE INDEX message_on_conversationId ON message(conversationId);
                CREATE INDEX index_message_on_conversationId_createdAt ON message(conversationId, createdAt);
                CREATE TABLE exchangeRate (ledgerId INTEGER NOT NULL REFERENCES ledger(id) ON DELETE CASCADE, currency TEXT NOT NULL, rate TEXT NOT NULL, source TEXT NOT NULL, asOf TEXT, updatedAt DATETIME NOT NULL, PRIMARY KEY (ledgerId, currency));
                CREATE INDEX exchangeRate_on_ledgerId ON exchangeRate(ledgerId);
                CREATE TABLE agentRun (
                    id INTEGER PRIMARY KEY NOT NULL,
                    conversationId INTEGER NOT NULL REFERENCES conversation(id) ON DELETE CASCADE,
                    userMessageId INTEGER NOT NULL REFERENCES message(id),
                    status TEXT NOT NULL CHECK (status IN ('running','complete','failed','aborted','interrupted')),
                    error TEXT,
                    createdAt DATETIME NOT NULL,
                    updatedAt DATETIME NOT NULL
                );
                CREATE UNIQUE INDEX agentRun_active ON agentRun(conversationId) WHERE status = 'running';
                CREATE TABLE agentTranscript (
                    conversationId INTEGER NOT NULL REFERENCES conversation(id) ON DELETE CASCADE,
                    id TEXT NOT NULL,
                    sequence INTEGER NOT NULL,
                    runId INTEGER REFERENCES agentRun(id),
                    sourceMessageId TEXT,
                    formatVersion INTEGER NOT NULL DEFAULT 1,
                    payload TEXT NOT NULL,
                    PRIMARY KEY (conversationId, id),
                    UNIQUE (conversationId, sequence)
                );
                CREATE TABLE agentToolExecution (
                    conversationId INTEGER NOT NULL,
                    assistantMessageId TEXT NOT NULL,
                    toolCallId TEXT NOT NULL,
                    name TEXT NOT NULL,
                    arguments TEXT NOT NULL,
                    result TEXT NOT NULL,
                    proposalId INTEGER REFERENCES message(id),
                    completedAt DATETIME NOT NULL,
                    PRIMARY KEY (conversationId, assistantMessageId, toolCallId),
                    FOREIGN KEY (conversationId, assistantMessageId) REFERENCES agentTranscript(conversationId, id) ON DELETE CASCADE
                );
                CREATE UNIQUE INDEX message_agent ON message(conversationId, agentMessageId);
                CREATE TABLE messageImage (id INTEGER PRIMARY KEY NOT NULL, messageId INTEGER NOT NULL REFERENCES message(id) ON DELETE CASCADE, mimeType TEXT NOT NULL, data BLOB NOT NULL, createdAt DATETIME NOT NULL);
                CREATE INDEX messageImage_on_messageId ON messageImage(messageId);
                CREATE TABLE conversation (
                    id INTEGER PRIMARY KEY NOT NULL,
                    ledgerId INTEGER REFERENCES ledger(id) ON DELETE CASCADE,
                    scope TEXT NOT NULL CHECK (scope IN ('home', 'ledger')),
                    referenceConversationId INTEGER REFERENCES conversation(id) ON DELETE SET NULL,
                    referenceUntil DATETIME,
                    agentHistoryVersion INTEGER NOT NULL DEFAULT 0,
                    createdAt DATETIME NOT NULL,
                    updatedAt DATETIME NOT NULL,
                    CHECK ((scope = 'ledger') = (ledgerId IS NOT NULL))
                );
                CREATE INDEX conversation_on_ledgerId ON conversation(ledgerId);
                CREATE UNIQUE INDEX conversation_home ON conversation(scope) WHERE scope = 'home';
                CREATE UNIQUE INDEX conversation_ledger ON conversation(ledgerId) WHERE scope = 'ledger';
                CREATE TABLE profile (
                    actorId INTEGER PRIMARY KEY NOT NULL,
                    displayName TEXT NOT NULL,
                    updatedAt DATETIME NOT NULL
                );
                CREATE TABLE receipt (
                    id INTEGER PRIMARY KEY NOT NULL,
                    ledgerId INTEGER NOT NULL REFERENCES ledger(id),
                    createdAt DATETIME NOT NULL,
                    expenseId INTEGER REFERENCES expense(id)
                );
                CREATE TABLE receiptInput (
                    messageId INTEGER PRIMARY KEY NOT NULL REFERENCES message(id),
                    receiptId INTEGER NOT NULL REFERENCES receipt(id)
                );
                CREATE TABLE contextSession (
                    id INTEGER PRIMARY KEY NOT NULL,
                    conversationId INTEGER NOT NULL REFERENCES conversation(id) ON DELETE CASCADE,
                    configurationKey TEXT NOT NULL,
                    systemPrompt TEXT NOT NULL,
                    createdAt DATETIME NOT NULL
                , coveredSequence INTEGER NOT NULL DEFAULT 0, summary TEXT NOT NULL DEFAULT '');
                CREATE INDEX contextSession_conversation ON contextSession(conversationId);
                CREATE TABLE contextRequest (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    sessionId INTEGER NOT NULL REFERENCES contextSession(id) ON DELETE CASCADE,
                    runId INTEGER NOT NULL REFERENCES agentRun(id) ON DELETE CASCADE,
                    boundary TEXT NOT NULL,
                    snapshot TEXT NOT NULL,
                    contributions TEXT NOT NULL,
                    createdAt DATETIME NOT NULL,
                    UNIQUE(runId, boundary)
                );
                CREATE TABLE agentMemory (
                    id TEXT NOT NULL,
                    version INTEGER NOT NULL,
                    actorId INTEGER NOT NULL,
                    ledgerId INTEGER REFERENCES ledger(id),
                    key TEXT NOT NULL,
                    text TEXT NOT NULL,
                    evidence TEXT NOT NULL,
                    deleted BOOLEAN NOT NULL,
                    sourceMessageId INTEGER REFERENCES message(id),
                    sourceSessionId INTEGER REFERENCES contextSession(id),
                    sourceCreatedAt DATETIME NOT NULL,
                    createdAt DATETIME NOT NULL,
                    PRIMARY KEY(id, version)
                );
                CREATE INDEX agentMemory_scope ON agentMemory(actorId,ledgerId);
                CREATE TABLE memoryExtraction (
                    runId INTEGER PRIMARY KEY NOT NULL REFERENCES agentRun(id),
                    actorId INTEGER NOT NULL,
                    sourceMessageId INTEGER NOT NULL UNIQUE REFERENCES message(id),
                    sourceSessionId INTEGER NOT NULL REFERENCES contextSession(id),
                    status TEXT NOT NULL DEFAULT 'pending',
                    attempts INTEGER NOT NULL DEFAULT 0,
                    error TEXT
                );
                CREATE TABLE action (
                    id TEXT PRIMARY KEY NOT NULL,
                    ledgerId INTEGER NOT NULL,
                    entity TEXT NOT NULL,
                    entityId INTEGER NOT NULL,
                    payload TEXT NOT NULL,
                    actorId INTEGER NOT NULL,
                    serverSeq INTEGER
                );
                CREATE INDEX action_entity ON action(entity, entityId, id);
                CREATE INDEX action_ledgerSeq ON action(ledgerId, serverSeq);
                CREATE TABLE syncClock (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    physicalMs INTEGER NOT NULL,
                    counter INTEGER NOT NULL
                );
                CREATE TABLE place (
                    id INTEGER PRIMARY KEY NOT NULL,
                    ledgerId INTEGER NOT NULL REFERENCES ledger(id) ON DELETE CASCADE,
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
                CREATE INDEX place_ledgerProvider ON place(ledgerId, provider, providerId);
                CREATE TABLE syncLedger (
                    ledgerId INTEGER PRIMARY KEY NOT NULL,
                    cursor INTEGER NOT NULL DEFAULT 0,
                    state TEXT NOT NULL,
                    sharedAt DATETIME NOT NULL
                );
                """)
        }
        migrator.registerMigration("avatar-v1") { db in
            try db.execute(sql: "ALTER TABLE participant ADD COLUMN avatar TEXT; ALTER TABLE profile ADD COLUMN avatar TEXT")
        }
        migrator.registerMigration("cloud-source-v1") { db in
            try db.execute(sql: """
                ALTER TABLE conversation ADD COLUMN source TEXT NOT NULL DEFAULT 'local' CHECK (source IN ('local', 'cloud'));
                DROP INDEX conversation_home;
                DROP INDEX conversation_ledger;
                CREATE UNIQUE INDEX conversation_home ON conversation(source) WHERE scope = 'home';
                CREATE UNIQUE INDEX conversation_ledger ON conversation(source, ledgerId) WHERE scope = 'ledger';
                """)
        }
        migrator.registerMigration("plan-v1") { db in
            try db.execute(sql: """
                CREATE TABLE plan (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER NOT NULL REFERENCES ledger(id) ON DELETE RESTRICT, kind TEXT NOT NULL, title TEXT NOT NULL, placeId INTEGER REFERENCES place(id) ON DELETE SET NULL, endPlaceId INTEGER REFERENCES place(id) ON DELETE SET NULL, startDate TEXT, startTime TEXT, endDate TEXT, endTime TEXT, timeZone TEXT, endTimeZone TEXT, confirmation TEXT, note TEXT, canceledAt DATETIME, createdAt DATETIME NOT NULL, updatedAt DATETIME NOT NULL, deletedAt DATETIME, version INTEGER NOT NULL, createdBy INTEGER NOT NULL, updatedBy INTEGER NOT NULL);
                CREATE INDEX plan_on_ledgerId ON plan(ledgerId);
                ALTER TABLE ledger ADD COLUMN timeZone TEXT;
                ALTER TABLE expense ADD COLUMN planId INTEGER;
                """)
        }
        migrator.registerMigration("memory-cloud-only") { db in
            try db.execute(sql: "DROP TABLE memoryExtraction; DROP TABLE agentMemory;")
        }
        migrator.registerMigration("receipt-plan-v1") { db in
            try db.execute(sql: "ALTER TABLE receipt ADD COLUMN planId INTEGER")
        }
        migrator.registerMigration("participant-guest-v1") { db in
            try db.execute(sql: "ALTER TABLE participant ADD COLUMN isGuest BOOLEAN NOT NULL DEFAULT 0 CHECK (isGuest IN (0, 1))")
        }
        migrator.registerMigration("billing-access-v1") { db in
            try db.execute(sql: """
                CREATE TABLE billingAccess (id INTEGER PRIMARY KEY CHECK (id = 1), proExpiresAt DATETIME);
                INSERT INTO billingAccess (id) VALUES (1);
                CREATE TABLE billingActor (actorId INTEGER PRIMARY KEY NOT NULL);
                """)
        }
        migrator.registerMigration("message-image-file-v1") { db in
            try db.execute(sql: "ALTER TABLE messageImage RENAME TO messageImageBlob")
            try db.execute(sql: """
                CREATE TABLE messageImage (id INTEGER PRIMARY KEY NOT NULL, messageId INTEGER NOT NULL REFERENCES message(id) ON DELETE CASCADE, mimeType TEXT NOT NULL, byteCount INTEGER NOT NULL, sha256 TEXT NOT NULL, createdAt DATETIME NOT NULL);
                """)
            for row in try Row.fetchAll(db, sql: "SELECT * FROM messageImageBlob ORDER BY rowid") {
                let id = (row["id"] as EntityID).description, data: Data = row["data"]
                try MessageImageFile.write(attachmentDirectory, id: id, data: data)
                try db.execute(sql: "INSERT INTO messageImage (id, messageId, mimeType, byteCount, sha256, createdAt) VALUES (?, ?, ?, ?, ?, ?)",
                               arguments: [id, row["messageId"], row["mimeType"], data.count, MessageImageFile.sha256(data), row["createdAt"]])
            }
            // Old snapshots inlined base64 without an imageId to resolve it from; their sessions restart from the transcript.
            try db.execute(sql: """
                DROP TABLE messageImageBlob;
                CREATE INDEX messageImage_on_messageId ON messageImage(messageId);
                """)
            let imageSessions = try Int64.fetchAll(db, sql: "SELECT DISTINCT sessionId FROM contextRequest WHERE snapshot LIKE '%\"type\":\"image\"%' OR contributions LIKE '%\"type\":\"image\"%'")
            // Migrations defer foreign-key checks with enforcement disabled, so ON DELETE CASCADE does not run.
            try Table("contextRequest").filter(imageSessions.contains(Column("sessionId"))).deleteAll(db)
            try Table("contextSession").filter(imageSessions.contains(Column("id"))).deleteAll(db)
        }
        migrator.registerMigration("message-image-removed-v1") { db in
            try db.execute(sql: "ALTER TABLE messageImage ADD COLUMN removedAt DATETIME")
        }
        migrator.registerMigration("cloud-execution-v1") { db in
            try db.execute(sql: """
                CREATE TABLE cloudExecutionOutbox (
                  runId TEXT NOT NULL, seq INTEGER NOT NULL, epoch INTEGER NOT NULL,
                  payload TEXT NOT NULL,
                  PRIMARY KEY (runId, seq)
                );
                CREATE TABLE cloudPendingCancel (runId TEXT PRIMARY KEY NOT NULL);
                """)
        }
        migrator.registerMigration("plan-route-v1") { db in
            try db.execute(sql: "CREATE TABLE planRoute (messageId INTEGER PRIMARY KEY NOT NULL REFERENCES message(id) ON DELETE CASCADE, json TEXT NOT NULL)")
        }
        migrator.registerMigration("usage-v1") { db in
            try db.execute(sql: """
                CREATE TABLE usage (
                    id INTEGER PRIMARY KEY NOT NULL,
                    runId INTEGER NOT NULL REFERENCES agentRun(id) ON DELETE CASCADE,
                    kind TEXT NOT NULL,
                    input INTEGER NOT NULL, cacheRead INTEGER NOT NULL, cacheWrite INTEGER NOT NULL, output INTEGER NOT NULL,
                    requestInput INTEGER NOT NULL, requestCacheRead INTEGER NOT NULL, requestCacheWrite INTEGER NOT NULL,
                    searches INTEGER NOT NULL, cold BOOLEAN NOT NULL,
                    costMicros INTEGER, ttftMs INTEGER, durationMs INTEGER,
                    createdAt DATETIME NOT NULL
                );
                CREATE INDEX usage_on_runId ON usage(runId);
                """)
        }
        migrator.registerMigration("journey-map-v1") { db in
            try db.execute(sql: "CREATE TABLE journeyMapCache (ledgerId INTEGER PRIMARY KEY NOT NULL REFERENCES ledger(id) ON DELETE CASCADE, json TEXT NOT NULL)")
            try db.execute(sql: """
                CREATE TRIGGER journeyMapCache_on_deleted_ledger AFTER UPDATE OF deletedAt ON ledger
                WHEN NEW.deletedAt IS NOT NULL BEGIN
                    DELETE FROM journeyMapCache WHERE ledgerId = NEW.id;
                END
                """)
        }
        migrator.registerMigration("sync-generation-v1") { db in
            try db.execute(sql: "ALTER TABLE syncLedger ADD COLUMN generation TEXT")
        }
        migrator.registerMigration("backup-v1") { db in
            try db.execute(sql: "CREATE TABLE backupRevision (id INTEGER PRIMARY KEY CHECK (id = 1), revision INTEGER NOT NULL); INSERT INTO backupRevision VALUES (1, 0)")
            try db.execute(sql: "CREATE TABLE backupRecovery (id INTEGER PRIMARY KEY CHECK (id = 1), accountId TEXT, actorId TEXT NOT NULL, verified INTEGER NOT NULL DEFAULT 0)")
            try db.execute(sql: "CREATE TABLE receiptFile (receiptId INTEGER PRIMARY KEY NOT NULL REFERENCES receipt(id) ON DELETE CASCADE)")
            let tables = ["ledger", "participant", "member", "place", "plan", "expense", "expenseLine", "lineConsumer", "expensePayment",
                          "transfer", "receipt", "receiptInput", "conversation", "message", "messageImage", "profile", "exchangeRate", "agentTranscript", "agentToolExecution", "planRoute"]
            for table in tables {
                let changed = try db.columns(in: table).map { "OLD.\($0.name) IS NOT NEW.\($0.name)" }.joined(separator: " OR ")
                for event in ["INSERT", "UPDATE", "DELETE"] {
                    let condition = event == "UPDATE" ? " WHEN \(changed)" : ""
                    try db.execute(sql: "CREATE TRIGGER backup_\(table)_\(event) AFTER \(event) ON \(table)\(condition) BEGIN UPDATE backupRevision SET revision = revision + 1 WHERE id = 1; END")
                }
            }
            try db.execute(sql: "CREATE TRIGGER backup_sync_state AFTER UPDATE OF state ON syncLedger WHEN OLD.state != NEW.state BEGIN UPDATE backupRevision SET revision = revision + 1 WHERE id = 1; END")
            try db.execute(sql: "CREATE TRIGGER backup_action_INSERT AFTER INSERT ON action BEGIN UPDATE backupRevision SET revision = revision + 1 WHERE id = 1; END")
        }
        migrator.registerMigration("usage-prompt-v1") { db in
            try db.execute(sql: "ALTER TABLE usage ADD COLUMN prompt TEXT")
        }
        // Mirrored Cloud chats have no local transcript, so they cannot continue on the phone.
        migrator.registerMigration("stateless-cloud-v1", foreignKeyChecks: .immediate) { db in
            try db.execute(sql: "PRAGMA defer_foreign_keys = ON")
            try db.execute(sql: """
                DELETE FROM receiptInput WHERE messageId IN (SELECT m.id FROM message m JOIN conversation c ON c.id = m.conversationId WHERE c.source = 'cloud');
                DELETE FROM conversation WHERE source = 'cloud';
                DROP TABLE cloudExecutionOutbox;
                DROP TABLE cloudPendingCancel;
                """)
        }
        migrator.registerMigration("chat-relay-v1") { db in
            let bump = "UPDATE chatTurn SET version = version + 1 WHERE messageId IN"
            try db.execute(sql: """
                CREATE TABLE chatTurn (messageId INTEGER PRIMARY KEY NOT NULL REFERENCES message(id) ON DELETE CASCADE,
                                       version INTEGER NOT NULL DEFAULT 1, uploaded INTEGER NOT NULL DEFAULT 0);
                CREATE TABLE chatInbox (seq INTEGER PRIMARY KEY NOT NULL, conversation TEXT NOT NULL, turnId INTEGER NOT NULL,
                                        payload TEXT NOT NULL, receivedAt DATETIME NOT NULL);
                CREATE TABLE chatCursor (id INTEGER PRIMARY KEY CHECK (id = 1), seq INTEGER NOT NULL);
                INSERT INTO chatCursor (id, seq) VALUES (1, 0);
                CREATE TRIGGER chatTurn_message_insert AFTER INSERT ON message WHEN NEW.agentRunId IS NOT NULL
                BEGIN \(bump) (SELECT userMessageId FROM agentRun WHERE id = NEW.agentRunId); END;
                CREATE TRIGGER chatTurn_message_update AFTER UPDATE ON message WHEN NEW.agentRunId IS NOT NULL OR OLD.agentRunId IS NOT NULL
                BEGIN \(bump) (SELECT userMessageId FROM agentRun WHERE id IN (NEW.agentRunId, OLD.agentRunId)); END;
                CREATE TRIGGER chatTurn_message_delete AFTER DELETE ON message WHEN OLD.agentRunId IS NOT NULL
                BEGIN \(bump) (SELECT userMessageId FROM agentRun WHERE id = OLD.agentRunId); END;
                CREATE TRIGGER chatTurn_run_insert AFTER INSERT ON agentRun BEGIN \(bump) (NEW.userMessageId); END;
                CREATE TRIGGER chatTurn_run_update AFTER UPDATE ON agentRun BEGIN \(bump) (NEW.userMessageId); END;
                """)
        }
        migrator.registerMigration("capsule-v1") { db in
            try db.execute(sql: "CREATE TABLE agentCapsule (runId INTEGER PRIMARY KEY NOT NULL REFERENCES agentRun(id) ON DELETE CASCADE, sentAt DATETIME NOT NULL)")
        }
        migrator.registerMigration("cloud-sync-v1") { db in
            try db.execute(sql: "ALTER TABLE syncLedger ADD COLUMN shared BOOLEAN NOT NULL DEFAULT 0")
        }
        migrator.registerMigration("visit-v1") { db in
            try db.execute(sql: """
                CREATE TABLE visit (id INTEGER PRIMARY KEY NOT NULL, ledgerId INTEGER NOT NULL REFERENCES ledger(id) ON DELETE RESTRICT, countryCode TEXT NOT NULL, region TEXT, city TEXT NOT NULL, latitude DOUBLE NOT NULL, longitude DOUBLE NOT NULL, arrivedAt DATETIME NOT NULL, timeZone TEXT, createdAt DATETIME NOT NULL, updatedAt DATETIME NOT NULL, deletedAt DATETIME, version INTEGER NOT NULL, createdBy INTEGER NOT NULL, updatedBy INTEGER NOT NULL);
                CREATE INDEX visit_on_ledgerId ON visit(ledgerId);
                """)
            for event in ["INSERT", "UPDATE", "DELETE"] {
                try db.execute(sql: "CREATE TRIGGER backup_visit_\(event) AFTER \(event) ON visit BEGIN UPDATE backupRevision SET revision = revision + 1 WHERE id = 1; END")
            }
        }
        migrator.registerMigration("payment-card-tax-v1") { db in
            try db.execute(sql: """
                ALTER TABLE expense ADD COLUMN includedTaxMinor INTEGER;
                ALTER TABLE expensePayment ADD COLUMN cardNetwork TEXT;
                ALTER TABLE expensePayment ADD COLUMN cardLast4 TEXT;
                ALTER TABLE expensePayment ADD COLUMN cashbackMinor INTEGER;
                ALTER TABLE expensePayment ADD COLUMN cashbackCurrency TEXT;
                """)
        }
        migrator.registerMigration("receipt-dismissed-v1") { db in
            try db.execute(sql: "ALTER TABLE receipt ADD COLUMN dismissedAt DATETIME")
        }
        migrator.registerMigration("usage-response-v1") { db in
            try db.execute(sql: "ALTER TABLE usage ADD COLUMN response TEXT")
        }
        migrator.registerMigration("chat-history-v1") { db in
            try db.execute(sql: """
                CREATE TABLE chatHistoryText(messageId INTEGER PRIMARY KEY REFERENCES message(id) ON DELETE CASCADE, normalized TEXT NOT NULL);
                CREATE TRIGGER chatHistoryTextChanged AFTER UPDATE OF text,payload,kind,status ON message BEGIN
                    DELETE FROM chatHistoryText WHERE messageId=NEW.id;
                END;
                CREATE TABLE chatHistoryCursor(id TEXT PRIMARY KEY NOT NULL,runId INTEGER NOT NULL REFERENCES agentRun(id) ON DELETE CASCADE,
                    operation TEXT NOT NULL,payload TEXT NOT NULL);
                CREATE INDEX chatHistoryCursorRun ON chatHistoryCursor(runId);
                """)
        }
        migrator.registerMigration("execution-boundary-v1") { db in
            try db.execute(sql: """
                CREATE TABLE agentExecutionState(runId INTEGER PRIMARY KEY REFERENCES agentRun(id) ON DELETE CASCADE,
                    generation INTEGER NOT NULL DEFAULT 0, boundary TEXT, model TEXT);
                """)
        }
        migrator.registerMigration("receipt-thumbhash-v1") { db in
            try db.execute(sql: "ALTER TABLE receipt ADD COLUMN thumbhash TEXT")
        }
        migrator.registerMigration("message-image-thumbnail-v1") { db in
            try db.execute(sql: "ALTER TABLE messageImage ADD COLUMN thumbnailSha256 TEXT; ALTER TABLE messageImage ADD COLUMN thumbhash TEXT")
        }
        migrator.registerMigration("receipt-blobs-v1") { db in
            try db.execute(sql: """
                CREATE TABLE receiptPage (
                    receiptId INTEGER NOT NULL REFERENCES receipt(id) ON DELETE CASCADE,
                    page INTEGER NOT NULL,
                    imageHash TEXT NOT NULL,
                    imageBytes INTEGER NOT NULL,
                    originalHash TEXT,
                    originalBytes INTEGER,
                    PRIMARY KEY (receiptId, page)
                );
                CREATE INDEX receiptPage_on_imageHash ON receiptPage(imageHash);
                CREATE INDEX receiptPage_on_originalHash ON receiptPage(originalHash);
                DROP TABLE receiptFile;
                """)
            let changed = try db.columns(in: "receiptPage").map { "OLD.\($0.name) IS NOT NEW.\($0.name)" }.joined(separator: " OR ")
            for event in ["INSERT", "UPDATE", "DELETE"] {
                let condition = event == "UPDATE" ? " WHEN \(changed)" : ""
                try db.execute(sql: "CREATE TRIGGER backup_receiptPage_\(event) AFTER \(event) ON receiptPage\(condition) BEGIN UPDATE backupRevision SET revision = revision + 1 WHERE id = 1; END")
            }
            guard let receiptDirectory, let blobDirectory else { return }
            let blobs = BlobStore(directory: blobDirectory)
            func read(_ url: URL) throws -> Data? {
                FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
            }
            for id in try EntityID.fetchAll(db, sql: "SELECT id FROM receipt") {
                let folder = receiptDirectory.appendingPathComponent(id.description)
                for page in 1...ReceiptPage.limit {
                    let original = try read(folder.appendingPathComponent(ReceiptPage.original(page)))
                    guard let image = try read(folder.appendingPathComponent(ReceiptPage.image(page))) ?? original else { break }
                    try ReceiptPage.insert(db, blobs, receiptId: id, page: page, image: image, original: original)
                }
            }
        }
        migrator.registerMigration("receipt-reading-v1") { db in
            try db.execute(sql: """
                CREATE TABLE receiptReading (
                    receiptId INTEGER PRIMARY KEY NOT NULL REFERENCES receipt(id) ON DELETE CASCADE,
                    status TEXT NOT NULL CHECK (status IN ('running','ready','failed')),
                    draft TEXT,
                    error TEXT,
                    reply TEXT,
                    note TEXT NOT NULL DEFAULT '',
                    updatedAt DATETIME NOT NULL
                );
                DROP TABLE receiptInput;
                """)
            let changed = try db.columns(in: "receiptReading").map { "OLD.\($0.name) IS NOT NEW.\($0.name)" }.joined(separator: " OR ")
            for event in ["INSERT", "UPDATE", "DELETE"] {
                let condition = event == "UPDATE" ? " WHEN \(changed)" : ""
                try db.execute(sql: "CREATE TRIGGER backup_receiptReading_\(event) AFTER \(event) ON receiptReading\(condition) BEGIN UPDATE backupRevision SET revision = revision + 1 WHERE id = 1; END")
            }
        }
        migrator.registerMigration("receipt-page-thumbnail-v1") { db in
            try db.execute(sql: "ALTER TABLE receiptPage ADD COLUMN thumbnailHash TEXT; DROP TRIGGER backup_receiptPage_UPDATE")
            let changed = try db.columns(in: "receiptPage").map { "OLD.\($0.name) IS NOT NEW.\($0.name)" }.joined(separator: " OR ")
            try db.execute(sql: "CREATE TRIGGER backup_receiptPage_UPDATE AFTER UPDATE ON receiptPage WHEN \(changed) BEGIN UPDATE backupRevision SET revision = revision + 1 WHERE id = 1; END")
            guard let blobDirectory else { return }
            let blobs = BlobStore(directory: blobDirectory)
            for row in try Row.fetchAll(db, sql: "SELECT DISTINCT imageHash FROM receiptPage") {
                let image: String = row["imageHash"]
                guard let data = try? blobs.data(image), let thumbnail = ImageVariants.make(original: data)?.thumbnail else { continue }
                try db.execute(sql: "UPDATE receiptPage SET thumbnailHash = ? WHERE imageHash = ?", arguments: [try blobs.put(thumbnail), image])
            }
        }
        registerSyncMigrations(&migrator)
        return migrator
    }

    // New ids must sort after every stored row: several queries read "latest" as MAX(id) / ORDER BY rowid, and a clock set back between launches would otherwise hand out smaller ids.
    static func highestEntityID(_ db: Database) throws -> EntityID? {
        let tables = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
        let integerIdTables = try tables.filter { table in
            try db.columns(in: table).contains { $0.name == "id" && $0.type.uppercased() == "INTEGER" }
        }
        guard !integerIdTables.isEmpty else { return nil }
        let sql = integerIdTables.map { "SELECT MAX(id) AS id FROM \"\($0)\"" }.joined(separator: " UNION ALL ")
        return try EntityID.fetchOne(db, sql: "SELECT MAX(id) FROM (\(sql))")
    }

    static func isLegacy(at url: URL) throws -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let queue = try DatabaseQueue(path: url.path)
        defer { try? queue.close() }
        return try queue.read { db in
            guard try db.tableExists("grdb_migrations") else { return false }
            return !Set(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations")).isDisjoint(with: legacyIdentifiers)
        }
    }
}
