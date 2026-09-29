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

    public func harnessReferenceMessages(conversationId: String, until: String) throws -> [[String: Any]] {
        try writer.read { db in
            try HarnessJSON.rows(db, """
                SELECT role, text FROM message
                WHERE conversationId = ? AND status = 'complete' AND kind = 'text' AND createdAt < ? AND text != ''
                ORDER BY createdAt DESC LIMIT 20
                """, [conversationId, until])
        }
    }

    public func harnessProposalCards(conversationId: String) throws -> [[String: Any]] {
        try writer.read { db in
            try HarnessJSON.rows(db, """
                SELECT m.id, l.name AS targetLedgerName, m.proposalState AS state, m.payload FROM message m
                LEFT JOIN ledger l ON l.id = m.targetLedgerId
                WHERE m.conversationId = ? AND m.kind IN ('proposal', 'repayment', 'ledgerProposal')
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
