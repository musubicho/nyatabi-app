import Foundation
import GRDB
@testable import LedgerPersistence
import Testing

@Test func migratingDropsMirroredCloudChatsAndKeepsLocalOnes() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let queue = try DatabaseQueue(path: dir.appendingPathComponent("ledger.sqlite").path)
    let migrator = Migrations.migrator(attachmentDirectory: dir.appendingPathComponent("Attachments"))
    try migrator.migrate(queue, upTo: "usage-prompt-v1")
    try queue.write { db in
        for (conversation, source, message, run) in [(1, "cloud", 11, 21), (2, "local", 12, 22)] {
            try db.execute(sql: "INSERT INTO conversation (id, scope, source, createdAt, updatedAt) VALUES (?, 'home', ?, 0, 0)", arguments: [conversation, source])
            try db.execute(sql: "INSERT INTO message (id, conversationId, role, text, status, createdAt, updatedAt) VALUES (?, ?, 'user', 'hi', 'complete', 0, 0)",
                           arguments: [message, conversation])
            try db.execute(sql: "INSERT INTO agentRun (id, conversationId, userMessageId, status, createdAt, updatedAt) VALUES (?, ?, ?, 'complete', 0, 0)",
                           arguments: [run, conversation, message])
            try db.execute(sql: "UPDATE message SET agentRunId = ? WHERE id = ?", arguments: [run, message])
            try db.execute(sql: "INSERT INTO agentTranscript (conversationId, id, sequence, runId, payload) VALUES (?, ?, 1, ?, '{}')",
                           arguments: [conversation, String(message), run])
            try db.execute(sql: "INSERT INTO messageImage (id, messageId, mimeType, byteCount, sha256, createdAt) VALUES (?, ?, 'image/jpeg', 1, 'x', 0)",
                           arguments: [message + 100, message])
        }
    }
    try migrator.migrate(queue)
    try queue.read { db in
        #expect(try Int.fetchAll(db, sql: "SELECT id FROM conversation") == [2])
        #expect(try Int.fetchAll(db, sql: "SELECT id FROM message") == [12])
        #expect(try Int.fetchAll(db, sql: "SELECT id FROM agentRun") == [22])
        #expect(try Int.fetchAll(db, sql: "SELECT id FROM messageImage") == [112])
        let outbox = try db.tableExists("cloudExecutionOutbox")
        #expect(!outbox)
    }
}
