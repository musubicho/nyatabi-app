import Foundation
import GRDB
import LedgerDomain

public struct ContextCompactionPlan: Equatable, Sendable {
    public let runId: EntityID
    public let sessionId: EntityID?
    public let requestId: Int64?
    public let coveredSequence: Int
    public let input: String
    let evaluatedAt: Date
}

public struct ContextCompaction: Sendable {
    public let plan: ContextCompactionPlan
    public let summary: String
    public init(plan: ContextCompactionPlan, summary: String) { self.plan = plan; self.summary = summary }
}

extension LedgerStore {
    /// Only at a fresh user boundary. A recovery always uses its sealed request.
    public func contextCompactionPlan(_ prepared: PreparedAgentRun, now: Date = Date()) throws -> ContextCompactionPlan? {
        return try writer.read { db in
            let run = prepared.run
            guard try AgentRunRecord.fetchOne(db, key: run.id.description)?.status == .running else { throw AgentStoreError.staleRun }
            guard try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM contextRequest q JOIN agentRun r ON r.id=q.runId WHERE r.userMessageId=?
                """, arguments: [run.userMessageId.description]) == 0 else { return nil }
            let session = try Row.fetchOne(db, sql: "SELECT * FROM contextSession WHERE conversationId=? ORDER BY rowid DESC LIMIT 1",
                                          arguments: [run.conversationId.description])
            let request = try session.flatMap { try Row.fetchOne(db, sql: "SELECT * FROM contextRequest WHERE sessionId=? ORDER BY id DESC LIMIT 1", arguments: [$0["id"] as EntityID]) }
            let covered: Int = session?["coveredSequence"] ?? 0
            let entries = try Self.contextEntries(Self.transcript(db, run.conversationId)).filter { $0.sequence > covered }
            let users = try entries.indices.filter { try AgentJSON.object(entries[$0].payload)["role"] as? String == "user" }
            // Retain the two previous user turns, their complete tool batches, and current input.
            guard users.count > 3, let current = entries.last, current.id == run.userMessageId.description else { return nil }
            let end = users[users.count - 3]
            let older = Array(entries[..<end])
            guard let last = older.last,
                  try AgentJSON.object(last.payload)["role"] as? String == "assistant",
                  try AgentJSON.object(last.payload)["stopReason"] as? String == "stop" else { return nil }
            let size = entries.reduce(0) { $0 + $1.payload.utf8.count }
            let lastActivity = try Date.fetchOne(db, sql: "SELECT MAX(updatedAt) FROM agentRun WHERE conversationId=? AND userMessageId!=?",
                                                 arguments: [run.conversationId.description, run.userMessageId.description]) ?? now
            // ponytail: byte/idle heuristic, not a provider TTL or tokenizer. Replace with
            // measured token/cache policy when provider usage is exposed by AgentClient.
            guard size >= 96_000 || (size >= 24_000 && now.timeIntervalSince(lastActivity) >= 30 * 60) else { return nil }
            let messages = try older.map { entry in
                ["id": entry.id, "sequence": entry.sequence,
                 "message": try Self.modelMessage(db, AgentJSON.object(entry.payload), inlineImages: false)] as [String: Any]
            }
            let input = try AgentJSON.encode(["previousSummary": session?["summary"] as String? ?? "", "messages": messages])
            return ContextCompactionPlan(runId: run.id, sessionId: session.map { $0["id"] as EntityID },
                                         requestId: request?["id"], coveredSequence: last.sequence, input: input, evaluatedAt: now)
        }
    }
}
