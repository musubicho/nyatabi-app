import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    public func canHandOff(conversationId: EntityID) throws -> Bool {
        try writer.read { db in
            guard let conversation = try Conversation.fetchOne(db, key: conversationId.description) else { return false }
            let synced = "SELECT ledgerId FROM syncLedger WHERE state = 'active'"
            if let ledgerId = conversation.ledgerId {
                return try Bool.fetchOne(db, sql: "SELECT EXISTS(\(synced) AND ledgerId = ?)", arguments: [ledgerId.description])!
            }
            return try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM ledger WHERE deletedAt IS NULL AND archivedAt IS NULL AND id NOT IN (\(synced))")! == 0
        }
    }

    public func handedOffRuns() throws -> [AgentRunRecord] {
        try writer.read { try AgentRunRecord.fetchAll($0, sql: "SELECT r.* FROM agentRun r JOIN agentCapsule c ON c.runId = r.id ORDER BY c.sentAt") }
    }

    public func handOff(runId: EntityID, excludingLedgerIds: Set<String> = []) throws -> Data {
        let directory = attachmentDirectory
        let state = try writer.read { db -> (run: AgentRunRecord, store: [String: Any]) in
            guard let run = try AgentRunRecord.fetchOne(db, key: runId.description), run.status == .running else { throw AgentStoreError.staleRun }
            let conversation = run.conversationId.description
            let sessions = try Row.fetchAll(db, sql: "SELECT * FROM contextSession WHERE conversationId = ? ORDER BY rowid DESC LIMIT 1", arguments: [conversation])
            let covered: Int = sessions.last?["coveredSequence"] ?? 0
            let inline = { (message: [String: Any], images: Bool) in try Self.modelMessage(db, directory, message, inlineImages: images) }
            let transcript = try Self.contextEntries(Self.transcript(db, run.conversationId)).filter { $0.sequence > covered }.map { entry -> [String: Any] in
                ["id": entry.id, "sequence": entry.sequence, "runId": orNull(entry.runId?.description), "source": orNull(entry.sourceMessageId),
                 "message": try inline(AgentJSON.object(entry.payload), entry.sequence > covered)]
            }
            let requests = try Row.fetchAll(db, sql: """
                SELECT q.* FROM contextRequest q JOIN contextSession s ON s.id = q.sessionId WHERE s.conversationId = ?
                  AND s.id = (SELECT id FROM contextSession WHERE conversationId = ? ORDER BY rowid DESC LIMIT 1)
                  AND (q.id IN (SELECT MAX(id) FROM contextRequest GROUP BY sessionId) OR q.runId IN (SELECT id FROM agentRun WHERE userMessageId = ?))
                ORDER BY q.id
                """, arguments: [conversation, conversation, run.userMessageId.description]).map { row -> [String: Any] in
                let snapshot = try AgentJSON.object(row["snapshot"])
                let entries = try (snapshot["entries"] as? [[String: Any]] ?? []).map { entry in
                    var entry = entry
                    if let message = entry["message"] as? [String: Any] { entry["message"] = try inline(message, true) }
                    return entry
                }
                return ["id": row["id"] as Int64, "sessionId": (row["sessionId"] as EntityID).description, "runId": (row["runId"] as EntityID).description,
                        "boundary": row["boundary"] as String, "compacted": false, "entries": entries,
                        "contributions": try JSONSerialization.jsonObject(with: Data((row["contributions"] as String).utf8))]
            }
            let executions = try Row.fetchAll(db, sql: """
                SELECT * FROM agentToolExecution WHERE conversationId = ? AND assistantMessageId IN
                  (SELECT id FROM agentTranscript WHERE runId IN (SELECT id FROM agentRun WHERE userMessageId = ?))
                """, arguments: [conversation, run.userMessageId.description]).map { row -> [String: Any] in
                let result: String = row["result"]
                let object = try AgentJSON.object(result)
                let isError = object["isError"] as? Bool == true
                return ["assistantMessageId": row["assistantMessageId"] as String, "toolCallId": row["toolCallId"] as String, "resultJSON": result,
                        "isError": isError, "errorMessage": isError ? AgentJSON.text(object) : NSNull()]
            }
            let runs = try AgentRunRecord.filter(Column("userMessageId") == run.userMessageId.description).fetchAll(db).map { record -> [String: Any] in
                ["id": record.id.description, "userMessageId": record.userMessageId.description, "status": record.status.rawValue,
                 "createdAt": HarnessJSON.milliseconds(record.createdAt)]
            }
            return (run, ["conversationId": conversation, "runs": runs, "transcript": transcript, "sessions": try sessions.map(Self.harnessSession),
                          "requests": requests, "executions": executions])
        }
        var snapshot = state.store
        snapshot["reader"] = try capsuleReader(conversationId: state.run.conversationId, excludingLedgerIds: excludingLedgerIds)
        let data = try JSONSerialization.data(withJSONObject: snapshot)
        try writer.write { db in
            let stopped = try Self.transcript(db, state.run.conversationId).filter { try $0.runId == runId && AgentJSON.incomplete(AgentJSON.object($0.payload)) }.map(\.id)
            let ids = try AgentJSON.encode(stopped)
            try db.execute(sql: """
                DELETE FROM agentTranscript WHERE conversationId = ? AND id IN (SELECT value FROM json_each(?));
                DELETE FROM message WHERE agentRunId = ? AND (status = 'streaming' OR agentMessageId IN (SELECT value FROM json_each(?)));
                """, arguments: [state.run.conversationId.description, ids, runId.description, ids])
            try db.execute(sql: "INSERT OR REPLACE INTO agentCapsule (runId, sentAt) VALUES (?, ?)", arguments: [runId.description, Date()])
        }
        return data
    }

    private func capsuleReader(conversationId: EntityID, excludingLedgerIds: Set<String>) throws -> [String: Any] {
        let id = conversationId.description
        let conversation = try harnessConversation(id: id)
        let ledgerId = conversation?["ledgerId"] as? String
        let active = try harnessActiveLedgers().filter { !excludingLedgerIds.contains($0["id"] as? String ?? "") }
        var ledgers: [String: Any] = [:], facts: [String: Any] = [:], conversations: [String: Any] = [id: orNull(conversation)]
        let readable = ledgerId.map { [$0] } ?? active.compactMap { $0["id"] as? String }
        for ledger in Set(active.compactMap { $0["id"] as? String } + readable) { ledgers[ledger] = orNull(try harnessLedger(id: ledger)) }
        for ledger in readable { facts[ledger] = orNull(try harnessLedgerFacts(ledgerId: ledger)) }
        var references: [[String: Any]] = []
        if let reference = conversation?["referenceConversationId"] as? String, conversation?["referenceUntil"] is String {
            conversations[reference] = orNull(try harnessConversation(id: reference))
            references = try writer.read { db in
                try Row.fetchAll(db, sql: """
                    SELECT CAST(id AS TEXT) AS id, role, text, createdAt FROM message
                    WHERE conversationId = ? AND status = 'complete' AND kind = 'text' AND createdAt < (SELECT referenceUntil FROM conversation WHERE id = ?) AND text != '' ORDER BY createdAt DESC,id DESC LIMIT 20
                    """, arguments: [reference, id]).map { row in
                    ["id": row["id"] as String, "role": row["role"] as String, "text": String((row["text"] as String).suffix(1500)), "createdAt": HarnessJSON.milliseconds(row["createdAt"])]
                }
            }
        }
        let pending = try harnessPendingReceiptIds(conversationId: id)
        var receipts: [String: Any] = [:]
        if let ledgerId { for receipt in pending { receipts[receipt] = orNull(try harnessReceipt(id: receipt, conversationId: id, ledgerId: ledgerId)) } }
        return ["ledgers": ledgers, "facts": facts, "activeLedgers": active, "profile": orNull(try harnessProfile()), "conversations": conversations,
                "pendingReceiptIds": pending, "receipts": receipts, "references": references, "cards": try harnessProposalCards(conversationId: id)]
    }

    public func replayCapsule(runId: EntityID, ops: Data, status: String, reason: String?) throws {
        guard let run = try writer.read({ try AgentRunRecord.fetchOne($0, sql: "SELECT r.* FROM agentRun r JOIN agentCapsule c ON c.runId = r.id WHERE r.id = ?",
                                                                      arguments: [runId.description]) }) else { return }
        do {
            guard let operations = try JSONSerialization.jsonObject(with: ops) as? [[String: Any]] else { throw AgentStoreError.invalidMessage }
            for op in operations {
                switch op["op"] as? String {
                case "sealContext":
                    guard let request = op["request"] as? [String: Any] else { throw AgentStoreError.invalidMessage }
                    try harnessSealContext(request, replay: true)
                case "checkpoint":
                    guard let id = op["id"] as? String, let payload = op["payload"] as? String else { throw AgentStoreError.invalidMessage }
                    try checkpointAgentMessage(conversationId: run.conversationId, runId: run.id, id: id, payload: payload)
                case "commitToolExecution":
                    guard let commit = op["commit"] as? [String: Any] else { throw AgentStoreError.invalidMessage }
                    _ = try harnessCommitToolExecution(commit, proposalId: (op["proposalId"] as? String).flatMap { EntityID($0) })
                default: throw AgentStoreError.invalidMessage
                }
            }
            if status == "claimed" { return }
            let final: AgentRunStatus = status == "complete" ? .complete : status == "aborted" ? .aborted : .failed
            try finishAgentRun(conversationId: run.conversationId, runId: run.id, status: final, error: final == .complete ? nil : reason ?? status)
        } catch {
            if status == "claimed" { throw error }
            try? finishAgentRun(conversationId: run.conversationId, runId: run.id, status: .failed, error: error.localizedDescription)
        }
        try writer.write { try $0.execute(sql: "DELETE FROM agentCapsule WHERE runId = ?", arguments: [runId.description]) }
    }
}
