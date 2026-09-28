import AgentClient
import Foundation
import GRDB
import LedgerDomain

public struct AgentMemory: Codable, FetchableRecord, Sendable, Identifiable {
    public let id: String
    public let version: Int
    public let actorId: EntityID
    public let ledgerId: EntityID?
    public let key: String
    public let text: String
    public let evidence: String
    public let deleted: Bool
    public let sourceMessageId: EntityID?
    public let sourceSessionId: EntityID?
    public let sourceCreatedAt: Date
    public let createdAt: Date
}

public struct MemoryCandidate: Codable, Sendable {
    public enum Operation: String, Codable, Sendable { case remember, forget }
    public let key: String
    public let text: String
    public let evidence: String
    public let operation: Operation
    public init(key: String, text: String, evidence: String, operation: Operation = .remember) {
        self.key = key; self.text = text; self.evidence = evidence; self.operation = operation
    }
}

public struct MemoryExtractionJob: FetchableRecord, Decodable, Sendable {
    public let runId: EntityID
    public let sourceMessageId: EntityID
    public let sourceSessionId: EntityID
    public let text: String
    public let ledgerId: EntityID?
}

extension LedgerStore {
    /// Only completed runs from the new pipeline are eligible. No backfill of old
    /// conversations: extraction needs the session provenance and user evidence.
    static func queueMemoryExtraction(_ db: Database, runId: EntityID, actorId: EntityID) throws {
        try db.execute(sql: """
            INSERT OR IGNORE INTO memoryExtraction(runId,actorId,sourceMessageId,sourceSessionId)
            SELECT r.id, ?, r.userMessageId, q.sessionId
            FROM agentRun r JOIN contextRequest q ON q.runId = r.id JOIN message m ON m.id = r.userMessageId
            WHERE r.id = ? AND r.status = 'complete' AND TRIM(m.text) <> ''
            ORDER BY q.id DESC LIMIT 1
            """, arguments: [actorId.description, runId.description])
    }

    public func nextMemoryExtraction() throws -> MemoryExtractionJob? {
        try writer.read { db in
            try MemoryExtractionJob.fetchOne(db, sql: """
                SELECT j.*, m.text, c.ledgerId FROM memoryExtraction j
                JOIN message m ON m.id = j.sourceMessageId JOIN conversation c ON c.id = m.conversationId
                LEFT JOIN ledger l ON l.id = c.ledgerId
                WHERE j.actorId = ? AND j.status IN ('pending','failed') AND j.attempts < 3
                  AND (c.ledgerId IS NULL OR l.deletedAt IS NULL)
                ORDER BY m.createdAt, m.id LIMIT 1
                """, arguments: [actorId.description])
        }
    }

    public func failMemoryExtraction(runId: EntityID, error: String) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE memoryExtraction SET status='failed',attempts=attempts+1,error=? WHERE runId=? AND actorId=? AND status <> 'complete'",
                           arguments: [String(error.prefix(500)), runId.description, actorId.description])
        }
    }

    public func memories(ledgerId: EntityID? = nil, allLedgers: Bool = false) throws -> [AgentMemory] {
        try writer.read { db in
            try AgentMemory.fetchAll(db, sql: """
                SELECT m.* FROM agentMemory m LEFT JOIN ledger l ON l.id=m.ledgerId
                WHERE m.actorId=? AND (? OR m.ledgerId IS NULL OR m.ledgerId=?)
                  AND (m.ledgerId IS NULL OR l.deletedAt IS NULL)
                  AND m.version=(SELECT MAX(version) FROM agentMemory WHERE id=m.id)
                ORDER BY m.createdAt DESC,m.id
                """, arguments: [actorId.description, allLedgers, ledgerId?.description])
        }
    }

    public func completeMemoryExtraction(runId: EntityID, candidates: [MemoryCandidate]) throws {
        guard candidates.count <= 5, Set(candidates.map(\.key)).count == candidates.count else { throw AgentStoreError.invalidMessage }
        try writer.write { db in
            guard let job = try Row.fetchOne(db, sql: "SELECT * FROM memoryExtraction WHERE runId=? AND actorId=?", arguments: [runId.description, actorId.description]) else { throw AgentStoreError.staleRun }
            if (job["status"] as String) == "complete" { return }
            guard let source = try Message.fetchOne(db, key: job["sourceMessageId"] as EntityID), source.role == .user,
                  let conversation = try Conversation.fetchOne(db, key: source.conversationId.description) else { throw AgentStoreError.invalidMessage }
            for candidate in candidates {
                guard candidate.key.range(of: "^[a-z][a-z0-9_.-]{0,63}$", options: .regularExpression) != nil,
                      !candidate.evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      source.text.contains(candidate.evidence), candidate.evidence.count <= 1024,
                      candidate.text.count <= 500,
                      candidate.operation == .forget || !candidate.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AgentStoreError.invalidMessage }
                let id = "\(actorId.description)/\(conversation.ledgerId?.description ?? "user")/\(candidate.key)"
                let previous = try AgentMemory.fetchOne(db, sql: "SELECT * FROM agentMemory WHERE id=? ORDER BY version DESC LIMIT 1", arguments: [id])
                // A delayed extraction must not overwrite a newer correction or a manual removal.
                if let previous, previous.sourceCreatedAt >= source.createdAt { continue }
                let deleted = candidate.operation == .forget
                if deleted && previous == nil { continue }
                if previous?.text == candidate.text && previous?.deleted == deleted { continue }
                try db.execute(sql: "INSERT INTO agentMemory VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
                    arguments: [id, (previous?.version ?? 0) + 1, actorId.description, conversation.ledgerId?.description,
                                candidate.key, deleted ? "" : candidate.text, candidate.evidence, deleted, source.id.description,
                                job["sourceSessionId"] as EntityID, source.createdAt, Date()])
            }
            try db.execute(sql: "UPDATE memoryExtraction SET status='complete',error=NULL WHERE runId=?", arguments: [runId.description])
        }
    }

    public func forgetMemory(id: String) throws {
        try writer.write { db in
            guard let old = try AgentMemory.fetchOne(db, sql: "SELECT * FROM agentMemory WHERE id=? AND actorId=? ORDER BY version DESC LIMIT 1", arguments: [id, actorId.description]), !old.deleted else { return }
            let now = Date()
            try db.execute(sql: "INSERT INTO agentMemory VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
                           arguments: [old.id, old.version + 1, actorId.description, old.ledgerId?.description, old.key, "", "", true, nil, nil, now, now])
        }
    }

    public func memoryContributions(_ context: ContextAssembly) throws -> [ContextContribution] {
        let conversation = try writer.read { try Conversation.fetchOne($0, key: context.conversationId.description) }
        guard let conversation else { throw AgentStoreError.invalidMessage }
        let rows = try memories(ledgerId: conversation.ledgerId)
        var budget = 6000
        var additions = 0
        return rows.compactMap { memory in
            guard memory.sourceSessionId != context.sessionId else { return nil }
            let source = "memory:\(memory.id)"
            let prior = context.previousContributions.last { $0.source == source }
            if prior?.id == "memory:\(memory.id):v\(memory.version)" { return nil }
            if memory.deleted && prior == nil { return nil }
            let text = memory.deleted
                ? "记忆 \(memory.key) 已被撤销，不再作为偏好或规则使用。"
                : "\(memory.ledgerId == nil ? "用户明确的长期偏好" : "当前账本规则")：\(memory.text)\n来源消息：\(memory.sourceMessageId?.description ?? "用户管理")；版本：\(memory.version)"
            // Existing memories' corrections/retractions must not be starved by new memories.
            if prior == nil {
                guard additions < 20, text.count <= budget else { return nil }
                additions += 1; budget -= text.count
            }
            return ContextContribution(id: "\(memory.id):v\(memory.version)", kind: .memory,
                placement: context.isNewSession ? .sessionStart : (context.isAfterTools ? .afterToolResults : .beforeCurrentUserMessage),
                content: [.text(text)], source: source, sourceSessionId: memory.sourceSessionId)
        }
    }
}
