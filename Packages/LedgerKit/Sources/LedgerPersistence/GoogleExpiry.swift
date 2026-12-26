import Foundation
import GRDB
import LedgerDomain

// Google Maps terms allow keeping place IDs only; everything else a Lite or Places result brought in goes 30 days after it was fetched,
// including the reply written from it and the tool result the model saw.
extension LedgerStore {
    public static let googleContentLifetime: TimeInterval = 30 * 86_400

    public func expireGoogleContent(now: Date = Date()) throws {
        try writer.write { try Self.expireGoogleContent($0, now: now) }
    }

    static func expireGoogleContent(_ db: Database, now: Date) throws {
        let cutoff = (now.timeIntervalSince1970 - googleContentLifetime) * 1000
        for var card in try Message.filter(Column("kind") == MessageKind.nearbyResult.rawValue).fetchAll(db) {
            guard let payload = try? AgentJSON.object(card.payload ?? ""), payload["status"] as? String == "ok",
                  let backend = payload["backend"] as? String, backend == "lite" || backend == "places",
                  let fetchedAt = payload["fetchedAt"] as? Double, fetchedAt < cutoff else { continue }
            let places = (payload["places"] as? [[String: Any]] ?? []).map { ["ref": $0["ref"] ?? 0, "placeId": $0["placeId"] ?? ""] }
            card.payload = try AgentJSON.encode(["status": "expired", "backend": backend, "cited": payload["cited"] ?? [Int](), "places": places])
            card.updatedAt = now
            try card.update(db)
            guard let runId = card.agentRunId?.description else { continue }
            try db.execute(sql: "UPDATE message SET text = '', updatedAt = ? WHERE agentRunId = ? AND role = 'assistant' AND kind = 'text'", arguments: [now, runId])
            for entry in try Row.fetchAll(db, sql: "SELECT rowid, payload FROM agentTranscript WHERE runId = ?", arguments: [runId]) {
                guard let scrubbed = scrub(entry["payload"]) else { continue }
                try db.execute(sql: "UPDATE agentTranscript SET payload = ? WHERE rowid = ?", arguments: [scrubbed, entry["rowid"] as Int64])
            }
            let results = try Row.fetchAll(db, sql: "SELECT rowid, result FROM agentToolExecution WHERE name IN ('search_nearby_places', 'repl', 'poll') AND assistantMessageId LIKE ?",
                                           arguments: [runId + ":%"])
            for row in results {
                guard let scrubbed = scrub(row["result"]) else { continue }
                try db.execute(sql: "UPDATE agentToolExecution SET result = ? WHERE rowid = ?", arguments: [scrubbed, row["rowid"] as Int64])
            }
        }
    }

    private static func scrub(_ json: String) -> String? {
        guard var object = try? AgentJSON.object(json) else { return nil }
        switch object["role"] as? String {
        // A repl or poll result in a run that searched Google may hold the places it read; scrub it whole.
        case "toolResult" where ["search_nearby_places", "repl", "poll"].contains(object["toolName"] as? String ?? ""):
            object["content"] = [["type": "text", "text": #"{"status":"expired","note":"Google Maps results older than 30 days were removed."}"#]]
        case "assistant":
            guard var content = object["content"] as? [[String: Any]] else { return nil }
            for index in content.indices where content[index]["type"] as? String == "text" {
                content[index]["text"] = "(Removed: this reply used Google Maps results older than 30 days.)"
            }
            object["content"] = content
        default:
            return nil
        }
        return try? AgentJSON.encode(object)
    }
}
