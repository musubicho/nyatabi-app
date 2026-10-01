import Foundation
import GRDB
import LedgerDomain

public enum HarnessJSON {
    public static func encode(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]), as: UTF8.self)
    }

    static func value(_ value: DatabaseValue) -> Any {
        switch value.storage {
        case .null: NSNull()
        case .int64(let int): String(int)
        case .double(let double): double
        case .string(let string): string
        case .blob(let data): data.base64EncodedString()
        }
    }

    static func rows(_ db: Database, _ sql: String, _ arguments: StatementArguments = []) throws -> [[String: Any]] {
        try Row.fetchAll(db, sql: sql, arguments: arguments).map { row in
            Dictionary(uniqueKeysWithValues: row.columnNames.map { ($0, value(row[$0] as DatabaseValue)) })
        }
    }

    static func row(_ db: Database, _ sql: String, _ arguments: StatementArguments = []) throws -> [String: Any]? {
        try rows(db, sql, arguments).first
    }

    static func milliseconds(_ date: Date) -> Double { date.timeIntervalSince1970 * 1000 }
}

extension LedgerStore {
    public func harnessLedgerFacts(ledgerId: String) throws -> [String: Any]? {
        try writer.read { db in
            guard let ledger = try HarnessJSON.row(db, "SELECT * FROM ledger WHERE id = ?", [ledgerId]) else { return nil }
            let expenses = try HarnessJSON.rows(db, "SELECT * FROM expense WHERE ledgerId = ? AND deletedAt IS NULL ORDER BY rowid", [ledgerId])
            return [
                "ledger": ledger,
                "exchangeRates": try HarnessJSON.rows(db, "SELECT * FROM exchangeRate WHERE ledgerId = ? ORDER BY currency", [ledgerId]),
                "participants": try HarnessJSON.rows(db, "SELECT * FROM participant WHERE ledgerId = ? ORDER BY createdAt, rowid", [ledgerId]),
                "members": try HarnessJSON.rows(db, "SELECT * FROM member WHERE ledgerId = ? ORDER BY createdAt, rowid", [ledgerId]),
                "places": try HarnessJSON.rows(db, "SELECT * FROM place WHERE ledgerId = ? ORDER BY rowid", [ledgerId]),
                "expenses": try expenses.map { expense in
                    let id = expense["id"] as! String
                    return [
                        "expense": expense,
                        "lines": try HarnessJSON.rows(db, "SELECT * FROM expenseLine WHERE expenseId = ? ORDER BY sortOrder, id", [id]),
                        "consumers": try HarnessJSON.rows(db, """
                            SELECT c.* FROM lineConsumer c JOIN expenseLine l ON l.id = c.lineId
                            WHERE l.expenseId = ? ORDER BY c.lineId, c.participantId
                            """, [id]),
                        "payments": try HarnessJSON.rows(db, "SELECT * FROM expensePayment WHERE expenseId = ? ORDER BY rowid", [id]),
                    ] as [String: Any]
                },
                "transfers": try HarnessJSON.rows(db, "SELECT * FROM transfer WHERE ledgerId = ? AND deletedAt IS NULL ORDER BY rowid", [ledgerId]),
                "plans": try HarnessJSON.rows(db, "SELECT * FROM plan WHERE ledgerId = ? AND deletedAt IS NULL ORDER BY startDate, startTime, rowid", [ledgerId]),
            ]
        }
    }

    public func harnessActiveLedgers() throws -> [[String: Any]] {
        try writer.read { db in
            try HarnessJSON.rows(db, "SELECT * FROM ledger WHERE deletedAt IS NULL AND archivedAt IS NULL ORDER BY createdAt DESC")
        }
    }

    public func harnessLedger(id: String) throws -> [String: Any]? {
        try writer.read { try HarnessJSON.row($0, "SELECT * FROM ledger WHERE id = ?", [id]) }
    }

    public func harnessProfile() throws -> [String: Any]? {
        try writer.read { db in
            try HarnessJSON.row(db, "SELECT displayName FROM profile WHERE actorId = ?", [actorId.description])
        }
    }

    public func harnessConversation(id: String) throws -> [String: Any]? {
        try writer.read { try HarnessJSON.row($0, "SELECT * FROM conversation WHERE id = ?", [id]) }
    }

    public func harnessPendingReceiptIds(conversationId: String) throws -> [String] {
        try writer.read { db in
            try String.fetchAll(db, sql: """
                SELECT r.id FROM receipt r WHERE r.id IN (
                  SELECT DISTINCT r2.id FROM receipt r2
                  JOIN receiptInput i ON i.receiptId = r2.id
                  JOIN message m ON m.id = i.messageId
                  WHERE m.conversationId = ? AND r2.expenseId IS NULL)
                ORDER BY r.createdAt DESC LIMIT 10
                """, arguments: [conversationId])
        }
    }

    public func harnessReceipt(id: String, conversationId: String, ledgerId: String) throws -> [String: Any]? {
        try writer.read { db in
            try HarnessJSON.row(db, """
                SELECT r.expenseId FROM receipt r JOIN receiptInput i ON i.receiptId = r.id
                JOIN message m ON m.id = i.messageId
                WHERE r.id = ? AND r.ledgerId = ? AND m.conversationId = ?
                LIMIT 1
                """, [id, ledgerId, conversationId])
        }
    }

    public func harnessReferenceMessages(conversationId: String, until: String, before: String?, limit: Int) throws -> [[String: Any]] {
        try writer.read { db in
            try HarnessJSON.rows(db, """
                SELECT CAST(id AS TEXT) AS id, role, text FROM message
                WHERE conversationId = ? AND status = 'complete' AND kind = 'text' AND createdAt < ? AND text != ''
                  AND (? IS NULL OR (createdAt, id) < (SELECT createdAt, id FROM message WHERE id = ? AND conversationId = ?))
                ORDER BY createdAt DESC, id DESC LIMIT ?
                """, [conversationId, until, before, before, conversationId, min(max(limit, 1), 21)])
        }
    }

    public func harnessProposalCards(conversationId: String) throws -> [[String: Any]] {
        try writer.read { db in
            try HarnessJSON.rows(db, """
                SELECT m.id, m.kind, l.name AS targetLedgerName, m.proposalState AS state, m.payload FROM message m
                LEFT JOIN ledger l ON l.id = m.targetLedgerId
                WHERE m.conversationId = ? AND m.kind IN ('proposal', 'repayment', 'ledgerProposal', 'planProposal', 'planChanges')
                ORDER BY m.createdAt
                """, [conversationId])
        }
    }

    public func harnessLoadContext(runId: String, afterTools: Bool) throws -> [String: Any] {
        try writer.read { db in
            guard let run = try AgentRunRecord.fetchOne(db, key: runId), run.status == .running else { throw AgentStoreError.staleRun }
            let raw = try Self.contextEntries(Self.transcript(db, run.conversationId))
            let boundary = afterTools ? "tools:\(raw.last?.id ?? "")" : "input"
            let prior = try Row.fetchOne(db, sql: """
                SELECT q.* FROM contextRequest q JOIN agentRun r ON r.id = q.runId
                WHERE r.userMessageId = ? ORDER BY q.id DESC LIMIT 1
                """, arguments: [run.userMessageId.description])
            let session: Row? = if let prior {
                try Row.fetchOne(db, sql: "SELECT * FROM contextSession WHERE id = ?", arguments: [prior["sessionId"] as EntityID])
            } else {
                try Row.fetchOne(db, sql: "SELECT * FROM contextSession WHERE conversationId = ? ORDER BY rowid DESC LIMIT 1", arguments: [run.conversationId.description])
            }
            let latest = try session.flatMap { try Row.fetchOne(db, sql: "SELECT * FROM contextRequest WHERE sessionId = ? ORDER BY id DESC LIMIT 1", arguments: [$0["id"] as EntityID]) }
            let existing = try Row.fetchOne(db, sql: "SELECT * FROM contextRequest WHERE runId = ? AND boundary = ?", arguments: [run.id.description, boundary])
            func entries(_ snapshot: String) throws -> Any {
                (try JSONSerialization.jsonObject(with: Data(snapshot.utf8)) as? [String: Any])?["entries"] ?? []
            }
            return [
                "run": ["id": run.id.description, "conversationId": run.conversationId.description,
                        "userMessageId": run.userMessageId.description, "createdAt": HarnessJSON.milliseconds(run.createdAt)],
                "entries": raw.map { ["id": $0.id, "sequence": $0.sequence] },
                "session": try session.map(Self.harnessSession) ?? NSNull(),
                "latest": try latest.map { row -> [String: Any] in
                    ["id": row["id"] as Int64, "entries": try entries(row["snapshot"]),
                     "contributions": try JSONSerialization.jsonObject(with: Data((row["contributions"] as String).utf8))]
                } ?? NSNull(),
                "existing": try existing.map { ["entries": try entries($0["snapshot"])] } ?? NSNull(),
                "recovered": prior != nil,
            ]
        }
    }

    public func harnessMessages(conversationId: String, ids: [String]) throws -> [[String: Any]] {
        try writer.read { db in
            let byId = Dictionary(uniqueKeysWithValues: try Self.transcript(db, EntityID(conversationId) ?? EntityID(rawValue: 0)).map { ($0.id, $0) })
            return try ids.map { id in
                guard let entry = byId[id] else { throw AgentStoreError.invalidMessage }
                return ["id": id, "message": try Self.modelMessage(db, AgentJSON.object(entry.payload), inlineImages: true)]
            }
        }
    }

    public func harnessCompactionState(runId: String) throws -> [String: Any] {
        try writer.read { db in
            guard let run = try AgentRunRecord.fetchOne(db, key: runId), run.status == .running else { throw AgentStoreError.staleRun }
            let eligible = try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM contextRequest q JOIN agentRun r ON r.id=q.runId WHERE r.userMessageId=?
                """, arguments: [run.userMessageId.description]) == 0
            let session = try Row.fetchOne(db, sql: "SELECT * FROM contextSession WHERE conversationId=? ORDER BY rowid DESC LIMIT 1",
                                           arguments: [run.conversationId.description])
            let request = try session.flatMap { try Row.fetchOne(db, sql: "SELECT * FROM contextRequest WHERE sessionId=? ORDER BY id DESC LIMIT 1", arguments: [$0["id"] as EntityID]) }
            let covered: Int = session?["coveredSequence"] ?? 0
            let entries = try Self.contextEntries(Self.transcript(db, run.conversationId)).filter { $0.sequence > covered }
            let lastActivity = try Date.fetchOne(db, sql: "SELECT MAX(updatedAt) FROM agentRun WHERE conversationId=? AND userMessageId!=?",
                                                 arguments: [run.conversationId.description, run.userMessageId.description])
            return [
                "run": ["id": run.id.description, "userMessageId": run.userMessageId.description],
                "eligible": eligible,
                "session": try session.map(Self.harnessSession) ?? NSNull(),
                "requestId": (request?["id"] as Int64?).map { $0 as Any } ?? NSNull(),
                "entries": try entries.map { entry in
                    ["id": entry.id, "sequence": entry.sequence, "payloadBytes": entry.payload.utf8.count,
                     "messageJSON": try AgentJSON.encode(Self.modelMessage(db, AgentJSON.object(entry.payload), inlineImages: false))] as [String: Any]
                },
                "lastActivity": lastActivity.map { HarnessJSON.milliseconds($0) as Any } ?? NSNull(),
            ]
        }
    }

    public func harnessMemories(ledgerId: String?) throws -> [[String: Any]] {
        try memories(ledgerId: ledgerId.flatMap(EntityID.init)).map { memory in
            ["id": memory.id, "version": memory.version, "ledgerId": memory.ledgerId?.description ?? NSNull(),
             "key": memory.key, "text": memory.text, "deleted": memory.deleted,
             "sourceMessageId": memory.sourceMessageId?.description ?? NSNull(),
             "sourceSessionId": memory.sourceSessionId?.description ?? NSNull()] as [String: Any]
        }
    }

    private static func harnessSession(_ row: Row) throws -> [String: Any] {
        ["id": (row["id"] as EntityID).description, "configurationKey": row["configurationKey"] as String,
         "systemPrompt": row["systemPrompt"] as String, "coveredSequence": row["coveredSequence"] as Int,
         "summary": row["summary"] as String]
    }
}

extension LedgerStore {
    public func harnessSealContext(_ request: [String: Any]) throws {
        guard let runId = request["runId"] as? String, let sessionId = request["sessionId"] as? String,
              let boundary = request["boundary"] as? String, let entries = request["entries"] as? [Any],
              let contributions = request["contributions"] as? [Any] else { throw AgentStoreError.invalidMessage }
        let expected = request["expectedLatestRequestId"] as? Int64
        let snapshot = try HarnessJSON.encode(["entries": entries, "version": 1])
        let contributionsJSON = try HarnessJSON.encode(contributions)
        try writer.write { db in
            guard let run = try AgentRunRecord.fetchOne(db, key: runId), run.status == .running else { throw AgentStoreError.staleRun }
            guard try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM contextRequest WHERE runId = ? AND boundary = ?", arguments: [runId, boundary]) == 0 else {
                throw AgentStoreError.identityConflict
            }
            let latest = try Int64.fetchOne(db, sql: "SELECT MAX(id) FROM contextRequest WHERE sessionId = ?", arguments: [sessionId])
            guard latest == expected else { throw AgentStoreError.staleRun }
            if let session = request["newSession"] as? [String: Any] {
                let currentSession = try String.fetchOne(db, sql: "SELECT id FROM contextSession WHERE conversationId=? ORDER BY rowid DESC LIMIT 1", arguments: [run.conversationId.description])
                let currentRequest = try currentSession.flatMap { try Int64.fetchOne(db, sql: "SELECT MAX(id) FROM contextRequest WHERE sessionId=?", arguments: [$0]) }
                guard currentSession == request["originalSessionId"] as? String, currentRequest == request["originalRequestId"] as? Int64 else { throw AgentStoreError.staleRun }
                guard let key = session["configurationKey"] as? String, let prompt = session["systemPrompt"] as? String,
                      let covered = session["coveredSequence"] as? Int, let summary = session["summary"] as? String else { throw AgentStoreError.invalidMessage }
                try db.execute(sql: "INSERT INTO contextSession(id,conversationId,configurationKey,systemPrompt,createdAt,coveredSequence,summary) VALUES (?, ?, ?, ?, ?, ?, ?)",
                               arguments: [sessionId, run.conversationId.description, key, prompt, run.createdAt, covered, summary])
            }
            if request["compacted"] as? Bool == true, let user = try Message.fetchOne(db, key: run.userMessageId.description) {
                try Message(id: EntityID(), conversationId: run.conversationId, role: .assistant, text: "", status: .complete,
                            createdAt: user.createdAt.addingTimeInterval(-0.001), updatedAt: Date(), kind: .compaction, agentRunId: run.id).insert(db)
            }
            try db.execute(sql: "INSERT INTO contextRequest(sessionId,runId,boundary,snapshot,contributions,createdAt) VALUES (?,?,?,?,?,?)",
                           arguments: [sessionId, runId, boundary, snapshot, contributionsJSON, Date()])
            // Each session's newest request is the frozen prefix the conversation continues from, so it stays.
            try db.execute(sql: """
                DELETE FROM contextRequest WHERE createdAt < ?
                  AND id < (SELECT MAX(id) FROM contextRequest latest WHERE latest.sessionId = contextRequest.sessionId)
                """, arguments: [Date().addingTimeInterval(-15 * 86_400)])
        }
    }

    public func harnessCommitToolExecution(_ commit: [String: Any]) throws -> [String: Any] {
        guard let conversationId = (commit["conversationId"] as? String).flatMap(EntityID.init), let runId = (commit["runId"] as? String).flatMap(EntityID.init),
              let assistantMessageId = commit["assistantMessageId"] as? String, let toolCallId = commit["toolCallId"] as? String,
              let name = commit["name"] as? String, let arguments = commit["arguments"] as? String,
              let outcome = commit["outcome"] as? [String: Any] else { throw AgentStoreError.invalidMessage }
        let recovered = (commit["recoveredRunId"] as? String).flatMap(EntityID.init)
        let decision: ProposalOutcome
        if let error = outcome["error"] as? String {
            decision = .rejected(error)
        } else if let text = outcome["text"] as? String {
            decision = .read(text)
        } else {
            guard let kind = (outcome["kind"] as? String).flatMap(MessageKind.init) else { throw AgentStoreError.invalidMessage }
            decision = .accepted(kind, targetLedgerId: (outcome["targetLedgerId"] as? String).flatMap(EntityID.init))
        }
        let execution = try commitAgentTool(conversationId: conversationId, runId: runId, assistantMessageId: assistantMessageId,
                                            toolCallId: toolCallId, name: name, arguments: arguments, outcome: decision, recoveredRunId: recovered)
        return ["resultJSON": execution.resultJSON, "isError": execution.isError, "errorMessage": orNull(execution.errorMessage)]
    }

    // A recovered call may name a tool that is not a card tool; it can only be committed as a rejection.
    func commitAgentTool(conversationId: EntityID, runId: EntityID, assistantMessageId: String, toolCallId: String, name: String,
                         arguments: String, outcome: ProposalOutcome, recoveredRunId: EntityID? = nil) throws -> AgentToolExecution {
        let canonical = try AgentJSON.encode(AgentJSON.object(arguments))
        return try writer.write { db -> AgentToolExecution in
            _ = try Self.activeRun(db, conversationId, recoveredRunId ?? runId)
            let entries = try Self.transcript(db, conversationId)
            let rejected = if case .rejected = outcome { true } else { false }
            guard let source = entries.first(where: { $0.id == assistantMessageId }),
                  recoveredRunId != nil || source.runId == runId, !AgentJSON.incomplete(try AgentJSON.object(source.payload)),
                  let call = try AgentJSON.calls(source.payload).first(where: { $0.id == toolCallId }), call.name == name,
                  Self.cardTools.contains(call.name) || Self.readTools.contains(call.name) || (recoveredRunId != nil && rejected),
                  call.arguments == canonical else { throw AgentStoreError.identityConflict }
            let execution = try Self.commitProposal(db, conversationId, source.id, call, outcome)
            if let recoveredRunId {
                let id = "recovered:\(source.id):\(call.id)"
                if !entries.contains(where: { $0.id == id }) {
                    try Self.insertTranscript(db, conversationId, id: id, runId: recoveredRunId, source: source.id, payload: execution.resultJSON)
                }
            }
            return execution
        }
    }

    public func harnessPendingCalls(conversationId: String) throws -> [[String: Any]] {
        try writer.read { db in
            try Self.pendingCalls(Self.contextEntries(Self.transcript(db, EntityID(conversationId) ?? EntityID(rawValue: 0)))).map { source, call in
                ["assistantMessageId": source.id, "id": call.id, "name": call.name, "arguments": call.arguments]
            }
        }
    }

    public func harnessNextMemoryJob() throws -> [String: Any]? {
        try nextMemoryExtraction().map { ["runId": $0.runId.description, "text": $0.text, "ledgerId": orNull($0.ledgerId?.description)] }
    }

    public func harnessCompleteMemoryJob(runId: String, candidates: [[String: Any]]) throws {
        guard let run = EntityID(runId) else { throw AgentStoreError.invalidMessage }
        try completeMemoryExtraction(runId: run, candidates: try candidates.map { value in
            guard let key = value["key"] as? String, let text = value["text"] as? String, let evidence = value["evidence"] as? String,
                  let operation = (value["operation"] as? String).flatMap(MemoryCandidate.Operation.init) else { throw AgentStoreError.invalidMessage }
            return MemoryCandidate(key: key, text: text, evidence: evidence, operation: operation)
        })
    }

    public func harnessCall(target: String, method: String, arguments: Data) throws -> Data {
        guard let args = try JSONSerialization.jsonObject(with: arguments) as? [Any] else { throw AgentStoreError.invalidMessage }
        func string(_ index: Int) throws -> String {
            guard index < args.count, let value = args[index] as? String else { throw AgentStoreError.invalidMessage }
            return value
        }
        func optional(_ index: Int) -> String? { index < args.count ? args[index] as? String : nil }
        func object(_ index: Int) throws -> [String: Any] {
            guard index < args.count, let value = args[index] as? [String: Any] else { throw AgentStoreError.invalidMessage }
            return value
        }
        let result: Any = switch (target, method) {
        case ("reader", "ledgerFacts"): orNull(try harnessLedgerFacts(ledgerId: string(0)))
        case ("reader", "activeLedgers"): try harnessActiveLedgers()
        case ("reader", "ledger"): orNull(try harnessLedger(id: string(0)))
        case ("reader", "profile"): orNull(try harnessProfile())
        case ("reader", "conversation"): orNull(try harnessConversation(id: string(0)))
        case ("reader", "pendingReceiptIds"): try harnessPendingReceiptIds(conversationId: string(0))
        case ("reader", "receipt"): orNull(try harnessReceipt(id: string(0), conversationId: string(1), ledgerId: string(2)))
        case ("reader", "referenceMessages"): try harnessReferenceMessages(conversationId: string(0), until: string(1), before: optional(2),
                                                                           limit: (args.count > 3 ? args[3] as? Int : nil) ?? 20)
        case ("reader", "proposalCards"): try harnessProposalCards(conversationId: string(0))
        case ("store", "loadContext"): try harnessLoadContext(runId: string(0), afterTools: args.count > 1 && args[1] as? Bool == true)
        case ("store", "messages"): try harnessMessages(conversationId: string(0), ids: (args.count > 1 ? args[1] as? [String] : nil) ?? [])
        case ("store", "sealContext"): try { try harnessSealContext(object(0)); return NSNull() }()
        case ("store", "compactionState"): try harnessCompactionState(runId: string(0))
        case ("store", "checkpoint"): try {
            guard let conversation = EntityID(try string(0)), let run = EntityID(try string(1)) else { throw AgentStoreError.invalidMessage }
            try checkpointAgentMessage(conversationId: conversation, runId: run, id: try string(2), payload: try string(3))
            return NSNull()
        }()
        case ("store", "commitToolExecution"): try harnessCommitToolExecution(object(0))
        case ("store", "pendingCalls"): try harnessPendingCalls(conversationId: string(0))
        case ("store", "memories"): try harnessMemories(ledgerId: optional(0))
        case ("store", "nextMemoryJob"): orNull(try harnessNextMemoryJob())
        case ("store", "completeMemoryJob"): try {
            guard args.count > 1, let candidates = args[1] as? [[String: Any]] else { throw AgentStoreError.invalidMessage }
            try harnessCompleteMemoryJob(runId: string(0), candidates: candidates)
            return NSNull()
        }()
        case ("store", "failMemoryJob"): try {
            guard let run = EntityID(try string(0)) else { throw AgentStoreError.invalidMessage }
            try failMemoryExtraction(runId: run, error: try string(1))
            return NSNull()
        }()
        default: throw AgentStoreError.invalidMessage
        }
        return try JSONSerialization.data(withJSONObject: result, options: [.fragmentsAllowed, .sortedKeys])
    }
}

func orNull(_ value: Any?) -> Any { value ?? NSNull() }
