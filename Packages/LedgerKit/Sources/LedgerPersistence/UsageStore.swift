import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    public func recordUsage(runId: EntityID, kind: String, input: Int, cacheRead: Int, cacheWrite: Int, output: Int,
                            requestInput: Int, requestCacheRead: Int, requestCacheWrite: Int, searches: Int, cold: Bool,
                            costUSD: Double?, ttftMs: Int?, durationMs: Int?, prompt: String? = nil, response: String? = nil) throws {
        let costMicros = costUSD.map { Int(($0 * 1_000_000).rounded()) }
        let now = clock()
        try writer.write {
            try $0.execute(sql: """
                INSERT INTO usage (id, runId, kind, input, cacheRead, cacheWrite, output, requestInput, requestCacheRead, requestCacheWrite, searches, cold, costMicros, ttftMs, durationMs, createdAt, prompt, response)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [EntityID().description, runId.description, kind, input, cacheRead, cacheWrite, output,
                                 requestInput, requestCacheRead, requestCacheWrite, searches, cold, costMicros, ttftMs, durationMs, now, prompt, response])
        }
    }

    public func clearUsage() throws {
        try writer.write { try $0.execute(sql: "DELETE FROM usage") }
    }

    public func usage(runId: EntityID) throws -> [UsageRow] {
        try fetchUsage("WHERE u.runId = ?", [runId.description])
    }

    public func usage(conversationId: EntityID) throws -> [UsageRow] {
        try fetchUsage("JOIN agentRun r ON r.id = u.runId WHERE r.conversationId = ?", [conversationId.description])
    }

    private func fetchUsage(_ clause: String, _ arguments: StatementArguments) throws -> [UsageRow] {
        try writer.read { db in
            try Row.fetchAll(db, sql: "SELECT u.* FROM usage u \(clause) ORDER BY u.createdAt, u.id", arguments: arguments).map { row in
                UsageRow(runId: (row["runId"] as Int64).description, kind: row["kind"], input: row["input"], cacheRead: row["cacheRead"],
                         cacheWrite: row["cacheWrite"], output: row["output"], requestInput: row["requestInput"],
                         requestCacheRead: row["requestCacheRead"], requestCacheWrite: row["requestCacheWrite"],
                         searches: row["searches"], cold: row["cold"], costMicros: row["costMicros"], ttftMs: row["ttftMs"],
                         durationMs: row["durationMs"], createdAt: row["createdAt"], prompt: row["prompt"], response: row["response"])
            }
        }
    }
}
