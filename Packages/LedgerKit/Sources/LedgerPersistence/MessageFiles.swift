import Foundation
import GRDB
import LedgerDomain
import Synchronization

// A table file the user sends with a chat message. The model sees its name and first rows in the message; a code-mode
// script reads the rest page by page through the harness port reader.readFile.
public struct AgentFile: Hashable, Sendable {
    public static let byteLimit = MessageFiles.byteLimit
    public static let countLimit = MessageFiles.countLimit

    public var name: String
    public var kind: TableFileKind
    public var data: Data

    public init(name: String, kind: TableFileKind, data: Data) {
        self.name = name
        self.kind = kind
        self.data = data
    }

    // The checks sending makes, for the composer to refuse a file when it is picked.
    public func validate() throws {
        _ = try MessageFiles.validate([self])
    }
}

public struct MessageFileInfo: Hashable, Sendable {
    public let id: EntityID
    public let name: String
    public let kind: TableFileKind
    public let byteCount: Int
}

public enum MessageFileError: Error, Equatable, Sendable, LocalizedError {
    case tooLarge, unreadable, unsupported, tooMany

    public var errorDescription: String? {
        switch self {
        case .tooLarge: String(localized: "This file is larger than 10 MB. Split it into smaller files and try again.", bundle: .module)
        case .unreadable: String(localized: "This file can't be read. Check that it is a CSV, TSV or Excel (.xlsx) file.", bundle: .module)
        case .unsupported: String(localized: "This file can't be read. Save it as .xlsx or CSV, without a password, and try again.", bundle: .module)
        case .tooMany: String(localized: "Send at most 3 files at a time.", bundle: .module)
        }
    }
}

public enum MessageFiles {
    public static let byteLimit = 10 * 1024 * 1024
    public static let countLimit = 3
    static let previewRows = 20
    static let previewSheets = 3
    static let previewCellLimit = 60
    static let pageLimit = 500

    struct Stored {
        let file: AgentFile
        let document: TableDocument
    }

    static func validate(_ files: [AgentFile]) throws -> [Stored] {
        guard files.count <= countLimit else { throw MessageFileError.tooMany }
        return try files.map { file in
            guard file.data.count <= byteLimit else { throw MessageFileError.tooLarge }
            do { return Stored(file: file, document: try TableFile.read(file.data, kind: file.kind)) }
            catch TableFileError.unsupported, TableFileError.encrypted { throw MessageFileError.unsupported }
            // A sheet past the reader's 64 MB expansion limit, from a small but highly compressed file.
            catch TableFileError.tooLarge { throw MessageFileError.tooLarge }
            catch { throw MessageFileError.unreadable }
        }
    }

    static func insert(_ db: Database, _ stored: Stored, messageId: EntityID, at now: Date) throws {
        let id = EntityID()
        try db.execute(sql: """
            INSERT INTO messageFile (id, messageId, name, kind, byteCount, data, preview, createdAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [id.description, messageId.description, stored.file.name, stored.file.kind.rawValue, stored.file.data.count,
                             stored.file.data, preview(id: id, stored), now])
    }

    // What the model reads in the user's message: enough to see the layout and plan a script.
    static func preview(id: EntityID, _ stored: Stored) -> String {
        // Model text is English whatever the phone's locale, so no ByteCountFormatter.
        let size = String(format: "%.1f KB", Double(stored.file.data.count) / 1024)
        var lines = [
            "The user attached a \(stored.file.kind.rawValue) file \"\(stored.file.name)\" (\(size)), file id \(id.description). "
                + "Read it in repl: tools.read_file({ file: \"\(id.description)\", sheet?, offset?, limit? (at most 500) }) returns "
                + "{ rows, total_rows, next_offset? }; to import it, tools.propose_import makes the card. Before the first call to either, "
                + "return tools.describe(name) for its details. Its sheets and first rows, "
                + "cells cut to \(previewCellLimit) characters:",
        ]
        for sheet in stored.document.sheets.prefix(previewSheets) {
            let columns = sheet.rows.map(\.count).max() ?? 0
            lines.append("Sheet \"\(sheet.name)\": \(sheet.rows.count) rows, \(columns) columns")
            for (index, row) in sheet.rows.prefix(previewRows).enumerated() {
                let cells = row.map { $0.count > previewCellLimit ? String($0.prefix(previewCellLimit)) + "…" : $0 }
                lines.append("\(index + 1): " + json(cells))
            }
        }
        if stored.document.sheets.count > previewSheets {
            lines.append("More sheets: " + stored.document.sheets.dropFirst(previewSheets).map { "\"\($0.name)\" (\($0.rows.count) rows)" }.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }

    static func previews(_ db: Database, messageId: EntityID) throws -> [String] {
        try String.fetchAll(db, sql: "SELECT preview FROM messageFile WHERE messageId = ? ORDER BY rowid", arguments: [messageId.description])
    }

    private static func json(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }
}

extension LedgerStore {
    public func hasMessageFiles(conversationId: EntityID) throws -> Bool {
        try writer.read { db in
            try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM messageFile f JOIN message m ON m.id = f.messageId WHERE m.conversationId = ?)",
                              arguments: [conversationId.description]) ?? false
        }
    }

    public func messageFiles(messageId: EntityID) throws -> [MessageFileInfo] {
        try writer.read { db in
            try Row.fetchAll(db, sql: "SELECT id, name, kind, byteCount FROM messageFile WHERE messageId = ? ORDER BY rowid", arguments: [messageId.description])
                .compactMap { row in
                    TableFileKind(rawValue: row["kind"]).map { MessageFileInfo(id: row["id"], name: row["name"], kind: $0, byteCount: row["byteCount"]) }
                }
        }
    }

    // reader.readFile: rows offset..<offset+limit of one sheet of a file sent in the run's conversation. Mistakes the
    // script can fix come back as { error } for the model; anything else throws.
    public func harnessReadFile(runId: String, arguments: [String: Any]) throws -> [String: Any] {
        func failure(_ message: String) -> [String: Any] { ["error": message] }
        guard let fileId = arguments["file"] as? String, EntityID(fileId) != nil else { return failure("file must be a file id from the attachment.") }
        let row = try writer.read { db in
            try Row.fetchOne(db, sql: """
                SELECT f.name, f.kind, f.data FROM messageFile f JOIN message m ON m.id = f.messageId
                JOIN agentRun r ON r.conversationId = m.conversationId WHERE f.id = ? AND r.id = ?
                """, arguments: [fileId, runId])
        }
        guard let row, let kind = TableFileKind(rawValue: row["kind"]) else { return failure("No file \(fileId) in this chat.") }
        let document = try fileCache.document(id: fileId) { try TableFile.read(row["data"], kind: kind) }
        let sheet: TableSheet
        if let name = arguments["sheet"] as? String {
            guard let found = document.sheets.first(where: { $0.name == name }) else {
                return failure("No sheet \"\(name)\". Sheets: \(document.sheets.map { "\"\($0.name)\"" }.joined(separator: ", ")).")
            }
            sheet = found
        } else {
            sheet = document.sheets[0]
        }
        let offset = (arguments["offset"] as? Int) ?? 0, limit = (arguments["limit"] as? Int) ?? 200
        guard offset >= 0 else { return failure("offset must be 0 or more.") }
        guard (1...MessageFiles.pageLimit).contains(limit) else { return failure("limit must be 1 to \(MessageFiles.pageLimit).") }
        let end = min(sheet.rows.count, offset + limit)
        var result: [String: Any] = [
            "name": row["name"] as String, "sheet": sheet.name, "sheets": document.sheets.map { ["name": $0.name, "rows": $0.rows.count] },
            "total_rows": sheet.rows.count, "offset": offset, "rows": offset < end ? Array(sheet.rows[offset..<end]) : [],
        ]
        if end < sheet.rows.count { result["next_offset"] = end }
        return result
    }
}

// The parsed workbook of the file a script is reading, so paging through a large sheet parses it once.
final class MessageFileCache: Sendable {
    private let entry = Mutex<(id: String, document: TableDocument)?>(nil)

    func document(id: String, _ load: () throws -> TableDocument) throws -> TableDocument {
        if let cached = entry.withLock({ $0?.id == id ? $0?.document : nil }) { return cached }
        let document = try load()
        entry.withLock { $0 = (id, document) }
        return document
    }
}
