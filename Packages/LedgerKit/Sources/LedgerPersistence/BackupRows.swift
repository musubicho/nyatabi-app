import CryptoKit
import Foundation
import GRDB

enum BackupValue: Codable, Equatable {
    case null, text(String), integer(Int64), real(Double), blob(Data)

    init(_ value: DatabaseValue) {
        switch value.storage {
        case .null: self = .null
        case .int64(let int): self = .integer(int)
        case .double(let double): self = .real(double)
        case .string(let string): self = .text(string)
        case .blob(let data): self = .blob(data)
        }
    }

    var databaseValue: DatabaseValue {
        switch self {
        case .null: .null
        case .text(let string): string.databaseValue
        case .integer(let int): int.databaseValue
        case .real(let double): double.databaseValue
        case .blob(let data): data.databaseValue
        }
    }

    private enum Tag: String, CodingKey { case i, r, b }

    init(from decoder: Decoder) throws {
        let single = try decoder.singleValueContainer()
        if single.decodeNil() { self = .null; return }
        if let string = try? single.decode(String.self) { self = .text(string); return }
        let tagged = try decoder.container(keyedBy: Tag.self)
        if let int = try tagged.decodeIfPresent(String.self, forKey: .i) {
            guard let value = Int64(int) else { throw BackupError.invalid(.manifestFile) }
            self = .integer(value)
        } else if let real = try tagged.decodeIfPresent(String.self, forKey: .r) {
            guard let value = Double(real) else { throw BackupError.invalid(.manifestFile) }
            self = .real(value)
        } else if let blob = try tagged.decodeIfPresent(String.self, forKey: .b) {
            guard let value = Data(base64Encoded: blob) else { throw BackupError.invalid(.manifestFile) }
            self = .blob(value)
        } else { throw BackupError.invalid(.manifestFile) }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .null:
            var single = encoder.singleValueContainer()
            try single.encodeNil()
        case .text(let string):
            var single = encoder.singleValueContainer()
            try single.encode(string)
        case .integer(let int):
            var tagged = encoder.container(keyedBy: Tag.self)
            try tagged.encode(String(int), forKey: .i)
        case .real(let double):
            var tagged = encoder.container(keyedBy: Tag.self)
            try tagged.encode("\(double)", forKey: .r)
        case .blob(let data):
            var tagged = encoder.container(keyedBy: Tag.self)
            try tagged.encode(data.base64EncodedString(), forKey: .b)
        }
    }
}

struct SegmentBody: Codable {
    var format = 1
    var table: String
    var key: String
    var columns: [String]
    var rows: [[BackupValue]]
}

enum BackupRows {
    static let rowid = "_rowid"

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    // Rows that change together share a segment; tables without a rule fall back to one segment per table.
    private static let rules: [String: (key: String, join: String)] = {
        let month = { (alias: String, column: String) in "\(alias).ledgerId || '/' || substr(\(alias).\(column), 1, 7)" }
        let chat = { (alias: String) in "\(alias).conversationId || '/' || substr(\(alias).createdAt, 1, 7)" }
        var rules: [String: (key: String, join: String)] = [
            "ledger": ("t.id", ""),
            "conversation": ("t.id", ""),
            "expense": (month("t", "occurredAt"), ""),
            "expenseLine": (month("e", "occurredAt"), "LEFT JOIN expense e ON e.id = t.expenseId"),
            "expensePayment": (month("e", "occurredAt"), "LEFT JOIN expense e ON e.id = t.expenseId"),
            "expenseReimbursement": (month("e", "occurredAt"), "LEFT JOIN expense e ON e.id = t.expenseId"),
            "lineConsumer": (month("e", "occurredAt"), "LEFT JOIN expenseLine l ON l.id = t.lineId LEFT JOIN expense e ON e.id = l.expenseId"),
            "transfer": (month("t", "occurredAt"), ""),
            "journalTx": (month("t", "occurredAt"), ""),
            "journalEntry": (month("x", "occurredAt"), "LEFT JOIN journalTx x ON x.id = t.txId"),
            "visit": (month("t", "arrivedAt"), ""),
            "receipt": (month("t", "createdAt"), ""),
            "receiptPage": (month("r", "createdAt"), "LEFT JOIN receipt r ON r.id = t.receiptId"),
            "receiptReading": (month("r", "createdAt"), "LEFT JOIN receipt r ON r.id = t.receiptId"),
            "message": (chat("t"), ""),
            "agentRun": (chat("t"), ""),
            "agentTranscript": ("t.conversationId || '/' || (t.sequence / 500)", ""),
            "agentToolExecution": ("t.conversationId || '/' || substr(t.completedAt, 1, 7)", ""),
            "action": ("t.ledgerId || '/' || (t.rowid / 1000)", ""),
        ]
        for table in ["participant", "member", "place", "plan", "planAlternative", "exchangeRate", "syncLedger", "syncParked", "journeyMapCache", "groupCardAccept"] {
            rules[table] = ("t.ledgerId", "")
        }
        for table in ["messageImage", "planRoute", "chatTurn", "chatHistoryText"] {
            rules[table] = (chat("m"), "LEFT JOIN message m ON m.id = t.messageId")
        }
        for table in ["agentCapsule", "agentExecutionState", "usage", "chatHistoryCursor", "agentRunLocation"] {
            rules[table] = (chat("r"), "LEFT JOIN agentRun r ON r.id = t.runId")
        }
        return rules
    }()

    static func tables(_ db: Database) throws -> [String] {
        try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations' ORDER BY name")
    }

    static func forEachSegment(_ db: Database, _ body: (SegmentBody) throws -> Void) throws {
        for table in try tables(db) {
            let info = try Row.fetchAll(db, sql: "PRAGMA table_info(\(table.quotedDatabaseIdentifier))")
            let names: [String] = info.map { $0["name"] }
            let keys = info.filter { ($0["pk"] as Int) > 0 }.sorted { ($0["pk"] as Int) < ($1["pk"] as Int) }
            let withoutRowid = try String.fetchOne(db, sql: "SELECT sql FROM sqlite_master WHERE name = ?", arguments: [table])?
                .uppercased().contains("WITHOUT ROWID") ?? false
            let aliased = keys.count == 1 && (keys[0]["type"] as String).uppercased() == "INTEGER"
            let columns = withoutRowid || aliased ? names : [rowid] + names
            let order = withoutRowid ? keys.map { "t.\(($0["name"] as String).quotedDatabaseIdentifier)" }.joined(separator: ", ") : "t.rowid"
            let selected = columns.map { $0 == rowid ? "t.rowid" : "t.\($0.quotedDatabaseIdentifier)" }.joined(separator: ", ")
            let identity = withoutRowid ? keys.compactMap { names.firstIndex(of: $0["name"]) } : [columns.firstIndex(of: rowid) ?? 0]
            let rule = rules[table] ?? ("'all'", "")
            let fetch = { (key: String, join: String) in
                try Row.fetchAll(db, sql: "SELECT coalesce(\(key), '_') AS _segment, \(selected) FROM \(table.quotedDatabaseIdentifier) t \(join) ORDER BY \(order)")
            }
            let rows = try (try? fetch(rule.key, rule.join)) ?? fetch("'all'", "")
            var groups: [String: [[BackupValue]]] = [:]
            for row in rows {
                let key = pathKey(row["_segment"] as DatabaseValue)
                groups[key, default: []].append(columns.indices.map { BackupValue(row[$0 + 1] as DatabaseValue) })
            }
            for key in groups.keys.sorted() {
                for part in try split(SegmentBody(table: table, key: key, columns: columns, rows: groups[key] ?? []), identity: identity) { try body(part) }
            }
        }
    }

    private static func pathKey(_ value: DatabaseValue) -> String {
        let text = String.fromDatabaseValue(value) ?? Int64.fromDatabaseValue(value).map(String.init) ?? "_"
        let cleaned = String(text.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "/") ? $0 : "_" })
        let parts = cleaned.split(separator: "/", omittingEmptySubsequences: true)
        return parts.isEmpty ? "_" : parts.joined(separator: "/")
    }

    // Buckets come from a hash of each row's key, so the same rows always land in the same sub-segment.
    private static func split(_ body: SegmentBody, identity: [Int]) throws -> [SegmentBody] {
        guard try !fits(body) else { return [body] }
        for bits in 1...8 {
            var buckets: [Int: [[BackupValue]]] = [:]
            for row in body.rows {
                let id = identity.map { "\(row[$0])" }.joined(separator: "|")
                let byte = Int(SHA256.hash(data: Data(id.utf8)).first { _ in true } ?? 0)
                buckets[byte & ((1 << bits) - 1), default: []].append(row)
            }
            let parts = buckets.keys.sorted().map { SegmentBody(table: body.table, key: "\(body.key)/p\(bits)-\($0)", columns: body.columns, rows: buckets[$0] ?? []) }
            if try parts.allSatisfy(fits) || bits == 8 { return parts }
        }
        return [body]
    }

    private static func fits(_ body: SegmentBody) throws -> Bool {
        guard body.rows.count <= BackupFiles.maximumRows else { return false }
        return try encoder.encode(body).count <= BackupFiles.maximumSegmentBytes
    }
}
