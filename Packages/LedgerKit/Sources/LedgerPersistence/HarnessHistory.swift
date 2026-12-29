import CryptoKit
import Foundation
import GRDB
import LedgerDomain

private struct HistoryError: Error {
    let code: String
    let message: String
}

private struct HistoryRecord {
    let message: Message
    let body: String
    let images: Bool
    var id: String { message.id.description }
    var source: String { message.kind == .text ? "text" : "card" }

    func result(_ text: String) -> [String: Any] {
        var value: [String: Any] = ["message_id": id, "sent_at": message.createdAt.ISO8601Format(),
                                    "role": message.role.rawValue, "source": source, "text": text]
        if images { value["attachments"] = ["images_present": true, "searchable_text": false] }
        if let state = message.proposalState { value["current_card_state"] = state.rawValue }
        return value
    }
}

private func historyInvalid(_ message: String) throws -> Never { throw HistoryError(code: "invalid_arguments", message: message) }

private struct HistoryInput {
    let values: [String: Any]

    func integer(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) throws -> Int {
        guard let value = values[key] else { return fallback }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue == Double(number.intValue), range.contains(number.intValue) else { try historyInvalid("Invalid \(key).") }
        return number.intValue
    }

    func date(_ key: String) throws -> Date? {
        guard let value = values[key] else { return nil }
        guard let text = value as? String,
              text.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$"#, options: .regularExpression) != nil else { try historyInvalid("Invalid \(key) timestamp.") }
        let format = ISO8601DateFormatter()
        if text.contains(".") { format.formatOptions.insert(.withFractionalSeconds) }
        guard let date = format.date(from: text) else { try historyInvalid("Invalid \(key) timestamp.") }
        let plain = ISO8601DateFormatter()
        let local = String(text.prefix(19)) + "Z"
        guard let calendarDate = plain.date(from: local), plain.string(from: calendarDate) == local else { try historyInvalid("Invalid \(key) calendar date.") }
        return date
    }
}

private struct HistoryPage {
    let runId: String
    let operation: String
    let generation: String
    let saved: HistoryCursor?
    let records: [HistoryRecord]
    let coverage: [String: Any]
    var canonical: [String: Any]

    func cursor(_ db: Database, _ start: Int, _ end: Int, _ offset: Int = 0) throws -> String {
        let id = UUID().uuidString
        let data = HistoryCursor(arguments: try canonical.mapValues(HarnessJSON.encode), generation: generation, start: start, end: end, offset: offset)
        try db.execute(sql: "INSERT INTO chatHistoryCursor(id,runId,operation,payload) VALUES (?,?,?,?)",
                       arguments: [id, runId, operation, String(decoding: try JSONEncoder().encode(data), as: UTF8.self)])
        return id
    }
}

private struct HistoryCursor: Codable {
    var arguments: [String: String]
    var generation: String
    var start: Int
    var end: Int
    var offset: Int
}

extension LedgerStore {
    public func prepareChatHistoryText() throws {
        while try writer.write({ db in
            let messages = try Message.fetchAll(db, sql: """
                SELECT m.* FROM message m LEFT JOIN chatHistoryText h ON h.messageId=m.id
                WHERE h.messageId IS NULL AND m.status='complete'
                    AND m.kind IN ('text','proposal','expenseChanges','expenseBackfill','repayment','ledgerProposal','planProposal','planChanges','booking','settingsChange','importProposal','feedback','actionProposal','uiCard','operationDone','operationProposal') LIMIT 200
                """)
            for message in messages {
                try db.execute(sql: "INSERT OR IGNORE INTO chatHistoryText(messageId,normalized) VALUES (?,?)",
                               arguments: [message.id.description, Self.historyNormalize(try Self.historyBody(message))])
            }
            return !messages.isEmpty
        }) {}
    }

    public func harnessChatHistory(runId: String, operation: String, arguments: [String: Any], withholdingOrigin: Bool = false) throws -> [String: Any] {
        do {
            return try writer.write { db in
                try autoreleasepool { try chatHistory(db, runId: runId, operation: operation, arguments: arguments, withholdingOrigin: withholdingOrigin) }
            }
        }
        catch let error as HistoryError { return ["error": ["code": error.code, "message": error.message]] }
    }

    private func chatHistory(_ db: Database, runId: String, operation: String, arguments: [String: Any], withholdingOrigin: Bool) throws -> [String: Any] {
        guard ["search", "read"].contains(operation) else { try historyInvalid("Unknown history operation.") }
        let keys: Set<String> = operation == "search" ? ["scope", "queries", "match", "mode", "from", "to", "role", "limit", "cursor"]
            : ["scope", "anchor_message_id", "before", "after", "cursor"]
        guard Set(arguments.keys).isSubset(of: keys) else { try historyInvalid("Unknown argument.") }
        guard let run = try AgentRunRecord.fetchOne(db, key: runId), run.status == .running,
              let current = try Conversation.fetchOne(db, key: run.conversationId.description),
              let upper = try Message.fetchOne(db, key: run.userMessageId.description), upper.conversationId == current.id else { throw AgentStoreError.staleRun(.historyRun) }
        try requireHistoryAccess(db, current)
        let (values, saved) = try Self.restoreHistoryCursor(db, runId: runId, operation: operation, arguments: arguments)
        let input = HistoryInput(values: values)
        let scope = values["scope"] as? String ?? "current"
        guard ["current", "origin"].contains(scope), values["scope"] == nil || values["scope"] is String else { try historyInvalid("Invalid scope.") }
        var conversation = current
        var originUntil: Date?
        if scope == "origin" {
            guard !withholdingOrigin else {
                throw HistoryError(code: "scope_unavailable", message: "The origin conversation is hidden while a ledger is locked.")
            }
            guard let id = current.referenceConversationId, let until = current.referenceUntil,
                  let origin = try Conversation.fetchOne(db, key: id.description), origin.scope == .home else {
                throw HistoryError(code: "scope_unavailable", message: "This chat has no origin conversation.")
            }
            conversation = origin; originUntil = until
            try requireHistoryAccess(db, origin)
        }
        let from = try input.date("from"), to = try input.date("to")
        if let from, let to, from >= to { try historyInvalid("from must precede to.") }
        let roles: Set<String> = ["user", "assistant"]
        if let role = values["role"], !((role as? String).map(roles.contains) ?? false) { try historyInvalid("Invalid role.") }

        let (records, generation) = try Self.loadHistory(db, conversation: conversation, upper: upper, originUntil: originUntil)
        if let saved, saved.generation != generation { throw HistoryError(code: "cursor_expired", message: "Earlier messages changed. Start the query again.") }
        var canonical = values
        canonical.removeValue(forKey: "cursor")
        canonical["scope"] = scope
        let coverage: [String: Any] = ["scope": scope, "before_message_id": upper.id.description, "before": upper.createdAt.ISO8601Format(),
                                       "complete": true, "images_searched": false]
        var page = HistoryPage(runId: runId, operation: operation, generation: generation, saved: saved, records: records, coverage: coverage, canonical: canonical)
        if operation == "search" { return try Self.searchHistory(db, input, &page, from: from, to: to) }
        return try Self.readHistory(db, input, &page)
    }

    private func requireHistoryAccess(_ db: Database, _ conversation: Conversation) throws {
        if let ledger = conversation.ledgerId {
            guard try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM ledger l JOIN member m ON m.ledgerId=l.id
                WHERE l.id=? AND l.deletedAt IS NULL AND m.actorId=? AND m.deletedAt IS NULL)
                """, arguments: [ledger.description, actorId.description]) == true else {
                throw HistoryError(code: "scope_unavailable", message: "This conversation is no longer accessible on this device.")
            }
        }
    }

    private static func restoreHistoryCursor(_ db: Database, runId: String, operation: String, arguments: [String: Any]) throws -> ([String: Any], HistoryCursor?) {
        guard let cursor = arguments["cursor"] else { return (arguments, nil) }
        guard let id = cursor as? String, !id.isEmpty, id.count <= 200,
              let row = try Row.fetchOne(db, sql: "SELECT * FROM chatHistoryCursor WHERE id=? AND runId=? AND operation=?",
                                         arguments: [id, runId, operation]) else {
            throw HistoryError(code: "cursor_expired", message: "The cursor is unavailable. Start the query again.")
        }
        let restored = try JSONDecoder().decode(HistoryCursor.self, from: Data((row["payload"] as String).utf8))
        guard operation == "read" else { return (arguments, restored) }
        guard arguments.count == 1 else { try historyInvalid("Pass only cursor to continue reading.") }
        return (try restored.arguments.mapValues { try JSONSerialization.jsonObject(with: Data($0.utf8), options: .fragmentsAllowed) }, restored)
    }

    private static func loadHistory(_ db: Database, conversation: Conversation, upper: Message, originUntil: Date?) throws -> ([HistoryRecord], String) {
        let rows = try Row.fetchAll(db, sql: """
            SELECT m.*, EXISTS(SELECT 1 FROM messageImage WHERE messageId=m.id) AS images,
                EXISTS(SELECT 1 FROM chatHistoryText WHERE messageId=m.id) AS cached
            FROM message m WHERE conversationId=? AND status='complete'
                AND kind IN ('text','proposal','expenseChanges','expenseBackfill','repayment','ledgerProposal','planProposal','planChanges','booking','settingsChange','importProposal','feedback','actionProposal','uiCard','operationDone','operationProposal')
                AND (createdAt,id) < (?,?) AND (? IS NULL OR createdAt < ?)
            ORDER BY createdAt,id
            """, arguments: [conversation.id.description, upper.createdAt, upper.id.description, originUntil, originUntil])
        var records: [HistoryRecord] = []
        var hash = SHA256()
        hash.update(data: Data("history-normalization-v1".utf8))
        for row in rows {
            let message = try Message(row: row)
            let body = try Self.historyBody(message)
            let record = HistoryRecord(message: message, body: body, images: row["images"])
            records.append(record)
            hash.update(data: try JSONSerialization.data(withJSONObject: [record.id, body, message.createdAt.timeIntervalSince1970,
                                                                          message.role.rawValue, record.images, message.proposalState?.rawValue ?? ""]))
            // Derived text is invalidated by database triggers, including non-Harness writers.
            if !(row["cached"] as Bool) {
                try db.execute(sql: "INSERT OR IGNORE INTO chatHistoryText(messageId,normalized) VALUES (?,?)",
                               arguments: [record.id, Self.historyNormalize(body)])
            }
        }
        return (records, hash.finalize().map { String(format: "%02x", $0) }.joined())
    }

    private static func searchHistory(_ db: Database, _ input: HistoryInput, _ page: inout HistoryPage, from: Date?, to: Date?) throws -> [String: Any] {
        let values = input.values, saved = page.saved, records = page.records
        guard let queries = values["queries"] as? [String], (1...8).contains(queries.count),
              queries.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.unicodeScalars.count <= 200 }) else { try historyInvalid("Supply 1–8 nonempty queries of at most 200 Unicode characters.") }
        let match = values["match"] as? String ?? "any", mode = values["mode"] as? String ?? "terms"
        guard ["any", "all"].contains(match), ["literal", "terms"].contains(mode),
              values["match"] == nil || values["match"] is String, values["mode"] == nil || values["mode"] is String else { try historyInvalid("Invalid match or mode.") }
        let limit = try input.integer("limit", 10, 1...20)
        page.canonical["match"] = match; page.canonical["mode"] = mode; page.canonical["limit"] = limit
        if let saved, try page.canonical.mapValues(HarnessJSON.encode) != saved.arguments { try historyInvalid("Keep the same arguments when paging a search.") }
        let groups = queries.map { query in mode == "literal" ? [Self.historyNormalize(query)] : Self.historyNormalize(query).split(whereSeparator: \.isWhitespace).map(String.init) }
        let predicate = groups.map { "(" + $0.map { _ in "instr(h.normalized,?) > 0" }.joined(separator: " AND ") + ")" }.joined(separator: match == "all" ? " AND " : " OR ")
        let ids = try HarnessJSON.encode(records.map(\.id))
        var binds = StatementArguments([ids])
        binds += StatementArguments(groups.flatMap { $0 })
        binds += [from, from, to, to, values["role"] as? String, values["role"] as? String, limit + 1, saved?.start ?? 0]
        let hits = try String.fetchAll(db, sql: """
            SELECT CAST(m.id AS TEXT) FROM message m JOIN chatHistoryText h ON h.messageId=m.id
            WHERE m.id IN (SELECT value FROM json_each(?)) AND (\(predicate))
                AND (? IS NULL OR m.createdAt>=?) AND (? IS NULL OR m.createdAt<?) AND (? IS NULL OR m.role=?)
            ORDER BY m.createdAt DESC,m.id DESC LIMIT ? OFFSET ?
            """, arguments: binds)
        let byId = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        let matches = hits.prefix(limit).compactMap { id -> [String: Any]? in
            guard let record = byId[id] else { return nil }
            let words = groups.flatMap { $0 }
            let range = words.compactMap { record.body.range(of: $0, options: [.caseInsensitive, .widthInsensitive]) }.min { $0.lowerBound < $1.lowerBound }
            let scalars = record.body.unicodeScalars
            let start = range.map { max(0, scalars.distance(from: scalars.startIndex, to: $0.lowerBound) - 80) } ?? 0
            let text = String(String.UnicodeScalarView(scalars.dropFirst(start).prefix(400)))
            var result = record.result(text)
            result["truncated"] = start > 0 || scalars.count > start + 400
            return result
        }
        return ["matches": matches, "has_more": hits.count > limit, "coverage": page.coverage,
                "next_cursor": hits.count > limit ? try page.cursor(db, (saved?.start ?? 0) + limit, records.count) : NSNull()]
    }

    private static func readHistory(_ db: Database, _ input: HistoryInput, _ page: inout HistoryPage) throws -> [String: Any] {
        let values = input.values, saved = page.saved, records = page.records
        let before = try input.integer("before", 3, 0...10), after = try input.integer("after", 3, 0...10)
        guard let anchor = values["anchor_message_id"] as? String, !anchor.isEmpty, anchor.count <= 200 else { try historyInvalid("anchor_message_id is required.") }
        guard let index = records.firstIndex(where: { $0.id == anchor }) else {
            if try Message.fetchOne(db, key: anchor) != nil { throw HistoryError(code: "scope_unavailable", message: "The anchor is outside this chat's readable history.") }
            throw HistoryError(code: "message_unavailable", message: "The original message is no longer available on this device.")
        }
        page.canonical["before"] = before; page.canonical["after"] = after
        var start = saved?.start ?? max(0, index - before)
        let end = saved?.end ?? min(records.count, index + after + 1)
        if saved == nil {
            // Never let long preceding messages consume the anchor's entire page.
            while start < index && records[start..<index].reduce(0, { $0 + $1.body.unicodeScalars.count }) >= 6000 { start += 1 }
        }
        var offset = saved?.offset ?? 0, position = start, budget = 12_000
        var output: [[String: Any]] = []
        while position < end && budget > 0 && output.count < 20 {
            let record = records[position]
            let scalars = record.body.unicodeScalars
            let fragment = String(String.UnicodeScalarView(scalars.dropFirst(offset).prefix(budget)))
            let size = fragment.unicodeScalars.count
            var value = record.result(fragment)
            value["offset"] = offset; value["truncated"] = offset > 0 || offset + size < scalars.count
            output.append(value); budget -= size
            if offset + size < scalars.count { offset += size; break }
            position += 1; offset = 0
        }
        return ["messages": output, "coverage": page.coverage,
                "previous_cursor": start > 0 ? try page.cursor(db, max(0, start - 20), start) : NSNull(),
                "next_cursor": position < records.count ? try page.cursor(db, position, min(records.count, max(end, position + 20)), offset) : NSNull()]
    }

    private static func historyNormalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func historyBody(_ message: Message) throws -> String {
        guard message.kind != .text, let payload = message.payload else { return message.text }
        var object = try JSONSerialization.jsonObject(with: Data(payload.utf8))
        // A card's program, data and tree are code and layout; its words are its header, what changed and what was submitted.
        if message.kind == .uiCard, let card = object as? [String: Any] { object = card.filter { ["head", "changes", "submitted"].contains($0.key) } }
        // An operation's words are what it said it did; its undo is the app's own record.
        if [.operationDone, .operationProposal].contains(message.kind), let ran = object as? [String: Any] {
            object = ran.filter { ["summary", "args", "done"].contains($0.key) }
        }
        // outcome holds a change card's undo snapshots, not words anyone would search for.
        let excluded: Set<String> = ["id", "version", "status", "state", "kind", "type", "outcome"]
        func values(_ value: Any) -> [String] {
            if let rows = value as? [Any] { return rows.flatMap(values) }
            if let fields = value as? [String: Any] {
                return fields.keys.sorted().filter { !excluded.contains($0) && !$0.lowercased().hasSuffix("id") && !$0.lowercased().hasSuffix("ids") }
                    .flatMap { key in fields[key].map(values) ?? [] }
            }
            if let string = value as? String { return [string] }
            if let number = value as? NSNumber { return [number.stringValue] }
            return []
        }
        return ([message.text] + values(object)).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
