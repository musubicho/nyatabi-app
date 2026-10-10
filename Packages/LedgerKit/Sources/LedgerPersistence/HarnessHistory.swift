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
                    AND m.kind IN ('text','proposal','repayment','ledgerProposal','planProposal','planChanges','booking') LIMIT 200
                """)
            for message in messages {
                try db.execute(sql: "INSERT OR IGNORE INTO chatHistoryText(messageId,normalized) VALUES (?,?)",
                               arguments: [message.id.description, Self.historyNormalize(try Self.historyBody(message))])
            }
            return !messages.isEmpty
        }) {}
    }

    public func harnessChatHistory(runId: String, operation: String, arguments: [String: Any]) throws -> [String: Any] {
        do { return try writer.write { db in try autoreleasepool { try chatHistory(db, runId: runId, operation: operation, arguments: arguments) } } }
        catch let error as HistoryError { return ["error": ["code": error.code, "message": error.message]] }
    }

    private func chatHistory(_ db: Database, runId: String, operation: String, arguments: [String: Any]) throws -> [String: Any] {
        func invalid(_ message: String) throws -> Never { throw HistoryError(code: "invalid_arguments", message: message) }
        guard ["search", "read"].contains(operation) else { try invalid("Unknown history operation.") }
        let keys: Set<String> = operation == "search" ? ["scope", "queries", "match", "mode", "from", "to", "role", "limit", "cursor"]
            : ["scope", "anchor_message_id", "before", "after", "cursor"]
        guard Set(arguments.keys).isSubset(of: keys) else { try invalid("Unknown argument.") }
        guard let run = try AgentRunRecord.fetchOne(db, key: runId), run.status == .running,
              let current = try Conversation.fetchOne(db, key: run.conversationId.description),
              let upper = try Message.fetchOne(db, key: run.userMessageId.description), upper.conversationId == current.id else { throw AgentStoreError.staleRun }
        func requireAccess(_ conversation: Conversation) throws {
            if let ledger = conversation.ledgerId {
                guard try Bool.fetchOne(db, sql: """
                    SELECT EXISTS(SELECT 1 FROM ledger l JOIN member m ON m.ledgerId=l.id
                    WHERE l.id=? AND l.deletedAt IS NULL AND m.actorId=? AND m.deletedAt IS NULL)
                    """, arguments: [ledger.description, actorId.description]) == true else {
                    throw HistoryError(code: "scope_unavailable", message: "This conversation is no longer accessible on this device.")
                }
            }
        }
        try requireAccess(current)
        var input = arguments
        var saved: HistoryCursor?
        if let cursor = input["cursor"] {
            guard let id = cursor as? String, !id.isEmpty, id.count <= 200,
                  let row = try Row.fetchOne(db, sql: "SELECT * FROM chatHistoryCursor WHERE id=? AND runId=? AND operation=?",
                                             arguments: [id, runId, operation]) else {
                throw HistoryError(code: "cursor_expired", message: "The cursor is unavailable. Start the query again.")
            }
            saved = try JSONDecoder().decode(HistoryCursor.self, from: Data((row["payload"] as String).utf8))
            if operation == "read" {
                guard input.count == 1 else { try invalid("Pass only cursor to continue reading.") }
                input = try saved!.arguments.mapValues { try JSONSerialization.jsonObject(with: Data($0.utf8), options: .fragmentsAllowed) }
            }
        }
        let scope = input["scope"] as? String ?? "current"
        guard ["current", "origin"].contains(scope), input["scope"] == nil || input["scope"] is String else { try invalid("Invalid scope.") }
        var conversation = current
        var originUntil: Date?
        if scope == "origin" {
            guard let id = current.referenceConversationId, let until = current.referenceUntil,
                  let origin = try Conversation.fetchOne(db, key: id.description), origin.scope == .home else {
                throw HistoryError(code: "scope_unavailable", message: "This chat has no origin conversation.")
            }
            conversation = origin; originUntil = until
            try requireAccess(origin)
        }
        func integer(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) throws -> Int {
            guard let value = input[key] else { return fallback }
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue == Double(number.intValue), range.contains(number.intValue) else { try invalid("Invalid \(key).") }
            return number.intValue
        }
        func date(_ key: String) throws -> Date? {
            guard let value = input[key] else { return nil }
            guard let text = value as? String,
                  text.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$"#, options: .regularExpression) != nil else { try invalid("Invalid \(key) timestamp.") }
            let format = ISO8601DateFormatter()
            if text.contains(".") { format.formatOptions.insert(.withFractionalSeconds) }
            guard let date = format.date(from: text) else { try invalid("Invalid \(key) timestamp.") }
            let plain = ISO8601DateFormatter()
            let local = String(text.prefix(19)) + "Z"
            guard let calendarDate = plain.date(from: local), plain.string(from: calendarDate) == local else { try invalid("Invalid \(key) calendar date.") }
            return date
        }
        let from = try date("from"), to = try date("to")
        if let from, let to, from >= to { try invalid("from must precede to.") }
        let roles: Set<String> = ["user", "assistant"]
        if let role = input["role"], !(role is String && roles.contains(role as! String)) { try invalid("Invalid role.") }

        let rows = try Row.fetchAll(db, sql: """
            SELECT m.*, EXISTS(SELECT 1 FROM messageImage WHERE messageId=m.id)
                OR EXISTS(SELECT 1 FROM receiptInput WHERE messageId=m.id) AS images,
                EXISTS(SELECT 1 FROM chatHistoryText WHERE messageId=m.id) AS cached
            FROM message m WHERE conversationId=? AND status='complete'
                AND kind IN ('text','proposal','repayment','ledgerProposal','planProposal','planChanges','booking')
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
        let generation = hash.finalize().map { String(format: "%02x", $0) }.joined()
        if let saved, saved.generation != generation { throw HistoryError(code: "cursor_expired", message: "Earlier messages changed. Start the query again.") }
        var canonical = input
        canonical.removeValue(forKey: "cursor")
        canonical["scope"] = scope
        func cursor(_ start: Int, _ end: Int, _ offset: Int = 0) throws -> String {
            let id = UUID().uuidString
            let data = HistoryCursor(arguments: try canonical.mapValues(HarnessJSON.encode), generation: generation, start: start, end: end, offset: offset)
            try db.execute(sql: "INSERT INTO chatHistoryCursor(id,runId,operation,payload) VALUES (?,?,?,?)",
                           arguments: [id, runId, operation, String(decoding: try JSONEncoder().encode(data), as: UTF8.self)])
            return id
        }
        let coverage: [String: Any] = ["scope": scope, "before_message_id": upper.id.description, "before": upper.createdAt.ISO8601Format(),
                                       "complete": true, "images_searched": false]
        if operation == "search" {
            guard let queries = input["queries"] as? [String], (1...8).contains(queries.count),
                  queries.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.unicodeScalars.count <= 200 }) else { try invalid("Supply 1–8 nonempty queries of at most 200 Unicode characters.") }
            let match = input["match"] as? String ?? "any", mode = input["mode"] as? String ?? "terms"
            guard ["any", "all"].contains(match), ["literal", "terms"].contains(mode),
                  input["match"] == nil || input["match"] is String, input["mode"] == nil || input["mode"] is String else { try invalid("Invalid match or mode.") }
            let limit = try integer("limit", 10, 1...20)
            canonical["match"] = match; canonical["mode"] = mode; canonical["limit"] = limit
            if let saved, try canonical.mapValues(HarnessJSON.encode) != saved.arguments { try invalid("Keep the same arguments when paging a search.") }
            let groups = queries.map { query in mode == "literal" ? [Self.historyNormalize(query)] : Self.historyNormalize(query).split(whereSeparator: \.isWhitespace).map(String.init) }
            let predicate = groups.map { "(" + $0.map { _ in "instr(h.normalized,?) > 0" }.joined(separator: " AND ") + ")" }.joined(separator: match == "all" ? " AND " : " OR ")
            let ids = try HarnessJSON.encode(records.map(\.id))
            var binds = StatementArguments([ids])
            binds += StatementArguments(groups.flatMap { $0 })
            binds += [from, from, to, to, input["role"] as? String, input["role"] as? String, limit + 1, saved?.start ?? 0]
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
            return ["matches": matches, "has_more": hits.count > limit, "coverage": coverage,
                    "next_cursor": hits.count > limit ? try cursor((saved?.start ?? 0) + limit, records.count) : NSNull()]
        }

        let before = try integer("before", 3, 0...10), after = try integer("after", 3, 0...10)
        guard let anchor = input["anchor_message_id"] as? String, !anchor.isEmpty, anchor.count <= 200 else { try invalid("anchor_message_id is required.") }
        guard let index = records.firstIndex(where: { $0.id == anchor }) else {
            if try Message.fetchOne(db, key: anchor) != nil { throw HistoryError(code: "scope_unavailable", message: "The anchor is outside this chat's readable history.") }
            throw HistoryError(code: "message_unavailable", message: "The original message is no longer available on this device.")
        }
        canonical["before"] = before; canonical["after"] = after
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
        return ["messages": output, "coverage": coverage,
                "previous_cursor": start > 0 ? try cursor(max(0, start - 20), start) : NSNull(),
                "next_cursor": position < records.count ? try cursor(position, min(records.count, max(end, position + 20)), offset) : NSNull()]
    }

    private static func historyNormalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func historyBody(_ message: Message) throws -> String {
        guard message.kind != .text, let payload = message.payload else { return message.text }
        let object = try JSONSerialization.jsonObject(with: Data(payload.utf8))
        let excluded: Set<String> = ["id", "version", "status", "state", "kind", "type"]
        func values(_ value: Any) -> [String] {
            if let rows = value as? [Any] { return rows.flatMap(values) }
            if let fields = value as? [String: Any] {
                return fields.keys.sorted().filter { !excluded.contains($0) && !$0.lowercased().hasSuffix("id") && !$0.lowercased().hasSuffix("ids") }
                    .flatMap { values(fields[$0]!) }
            }
            if let string = value as? String { return [string] }
            if let number = value as? NSNumber { return [number.stringValue] }
            return []
        }
        return ([message.text] + values(object)).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
