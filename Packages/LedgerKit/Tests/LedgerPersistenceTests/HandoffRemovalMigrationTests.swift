import Foundation
import GRDB
@testable import LedgerPersistence
import Testing

@Test func migratingEndsRunsLeftWithTheServerOrPausedForAnotherDevice() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    var configuration = Configuration()
    configuration.foreignKeysEnabled = false // The ledger chat's ledger row is not needed here.
    let queue = try DatabaseQueue(path: dir.appendingPathComponent("ledger.sqlite").path, configuration: configuration)
    let migrator = Migrations.migrator(attachmentDirectory: dir.appendingPathComponent("Attachments"))
    try migrator.migrate(queue, upTo: "group-card-accept-v1")
    try queue.write { db in
        for (conversation, message, run) in [(1, 11, 21), (2, 12, 22)] {
            try db.execute(sql: "INSERT INTO conversation (id, scope, ledgerId, source, createdAt, updatedAt) VALUES (?, ?, ?, 'local', 0, 0)",
                           arguments: [conversation, conversation == 1 ? "home" : "ledger", conversation == 1 ? nil : 5])
            try db.execute(sql: "INSERT INTO message (id, conversationId, role, text, status, createdAt, updatedAt) VALUES (?, ?, 'user', 'hi', 'complete', 0, 0)",
                           arguments: [message, conversation])
            try db.execute(sql: "INSERT INTO agentRun (id, conversationId, userMessageId, status, createdAt, updatedAt) VALUES (?, ?, ?, 'running', 0, 0)",
                           arguments: [run, conversation, message])
        }
        try db.execute(sql: "INSERT INTO agentCapsule (runId, sentAt) VALUES (21, 0)")
        try db.execute(sql: "INSERT INTO agentExecutionState (runId, generation, boundary, model) VALUES (22, 1, '{}', 'm')")
        try db.execute(sql: """
            INSERT INTO message (id, conversationId, role, text, status, kind, payload, agentRunId, createdAt, updatedAt)
            VALUES (13, 2, 'assistant', '', 'complete', 'executionLocation', '{}', 22, 0, 0)
            """)
    }
    try migrator.migrate(queue)
    try queue.write { db in
        #expect(try !db.tableExists("agentCapsule"))
        #expect(try Int.fetchAll(db, sql: "SELECT id FROM message WHERE kind = 'executionLocation'").isEmpty)
        #expect(try String.fetchOne(db, sql: "SELECT model FROM agentExecutionState WHERE runId = 22") == "m")
        #expect(try String.fetchOne(db, sql: "SELECT boundary FROM agentExecutionState WHERE runId = 22") == nil)
        try LedgerStore.failInterruptedStreams(db)
        #expect(try String.fetchAll(db, sql: "SELECT status FROM agentRun ORDER BY id") == ["interrupted", "interrupted"])
        #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM message WHERE agentRunId IN (21, 22) AND status = 'failed'") == 2)
    }
}
