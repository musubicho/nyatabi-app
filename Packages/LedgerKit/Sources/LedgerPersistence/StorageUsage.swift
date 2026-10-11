import Foundation
import GRDB
import LedgerDomain

public struct StorageUsage: Sendable, Equatable {
    public var cloudPhotos: Int64 = 0
    public var localPhotos: Int64 = 0
    public var receiptOriginals: Int64 = 0
    public var contextCache: Int64 = 0
    public var database: Int64 = 0
    public init() {}
}

public struct StoredPhoto: Sendable, Identifiable, Hashable {
    public let id: EntityID
    public let byteCount: Int64
    public let createdAt: Date
}

public struct PhotoGroup: Sendable, Identifiable, Hashable {
    public let id: EntityID
    public let ledgerName: String?
    public let photos: [StoredPhoto]
    public var byteCount: Int64 { photos.reduce(0) { $0 + $1.byteCount } }
}

public struct ReceiptOriginal: Sendable, Identifiable, Hashable {
    public let id: EntityID
    public let ledgerName: String
    public let byteCount: Int64
    public let createdAt: Date
}

extension LedgerStore {
    // A Cloud photo has another copy only once the server accepted its turn; a failed send is still local-only.
    private static let photoSourceSQL = "CASE WHEN c.source = 'cloud' AND m.agentRunId IS NOT NULL THEN 'cloud' ELSE 'local' END"

    public func storageUsage() throws -> StorageUsage {
        var usage = StorageUsage()
        for (photo, source) in try photos() where hasFile(photo.id) {
            if source == .cloud { usage.cloudPhotos += photo.byteCount } else { usage.localPhotos += photo.byteCount }
        }
        usage.receiptOriginals = try receiptOriginals().reduce(0) { $0 + $1.byteCount }
        usage.contextCache = try writer.read {
            try Int64.fetchOne($0, sql: "SELECT COALESCE(SUM(length(snapshot) + length(contributions)), 0) FROM contextRequest") ?? 0
        }
        let files = ["", "-wal", "-shm"].reduce(Int64(0)) { $0 + Self.fileSize(URL(fileURLWithPath: writer.path + $1)) }
        usage.database = max(0, files - usage.contextCache)
        return usage
    }

    public func photoGroups(source: ConversationSource) throws -> [PhotoGroup] {
        let rows = try writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT i.id, i.byteCount, i.createdAt, c.id AS conversationId, l.name AS ledgerName
                FROM messageImage i JOIN message m ON m.id = i.messageId JOIN conversation c ON c.id = m.conversationId
                LEFT JOIN ledger l ON l.id = c.ledgerId
                WHERE i.removedAt IS NULL AND \(Self.photoSourceSQL) = ? ORDER BY i.createdAt DESC
                """, arguments: [source.rawValue])
        }
        var groups: [EntityID: (name: String?, photos: [StoredPhoto])] = [:]
        for row in rows {
            let photo = StoredPhoto(id: row["id"], byteCount: row["byteCount"], createdAt: row["createdAt"])
            guard source == .cloud || hasFile(photo.id) else { continue }
            groups[row["conversationId"] as EntityID, default: (row["ledgerName"] as String?, [])].photos.append(photo)
        }
        return groups.map { PhotoGroup(id: $0.key, ledgerName: $0.value.name, photos: $0.value.photos) }.sorted { $0.byteCount > $1.byteCount }
    }

    public func receiptOriginals() throws -> [ReceiptOriginal] {
        try writer.read { db in
            // A file shared by several receipts is counted once: on one whose expense still exists, then on the earliest.
            try Row.fetchAll(db, sql: """
                WITH o AS (
                    SELECT p.receiptId, p.page, p.originalHash, p.originalBytes, r.createdAt, r.ledgerId,
                        EXISTS(SELECT 1 FROM expense e WHERE e.id = r.expenseId AND e.deletedAt IS NOT NULL) AS gone
                    FROM receiptPage p JOIN receipt r ON r.id = p.receiptId WHERE p.originalHash IS NOT NULL)
                SELECT o.receiptId AS id, o.createdAt, l.name, SUM(o.originalBytes) AS byteCount
                FROM o JOIN ledger l ON l.id = o.ledgerId
                WHERE NOT EXISTS (
                    SELECT 1 FROM o x WHERE x.originalHash = o.originalHash
                        AND (x.gone, x.createdAt, x.receiptId, x.page) < (o.gone, o.createdAt, o.receiptId, o.page))
                GROUP BY o.receiptId ORDER BY o.createdAt DESC
                """)
        }.map { ReceiptOriginal(id: $0["id"], ledgerName: $0["name"], byteCount: $0["byteCount"], createdAt: $0["createdAt"]) }
    }

    public func clearCloudPhotoFiles() throws {
        return try withFiles {
            for (photo, source) in try photos() where source == .cloud { try removeFile(photo.id) }
        }
    }

    public func evictCloudPhotoFiles(notOpenedSince cutoff: Date) throws {
        return try withFiles {
            for (photo, source) in try photos() where source == .cloud {
                let url = MessageImageFile.url(attachmentDirectory, photo.id.description)
                guard let opened = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, opened < cutoff else { continue }
                try removeFile(photo.id)
            }
        }
    }

    public func clearContextCache() throws {
        try writer.write { db in
            try db.execute(sql: "DELETE FROM contextSession WHERE conversationId NOT IN (SELECT conversationId FROM agentRun WHERE status = 'running')")
        }
        try writer.vacuum()
    }

    // The list shows one entry per file, so deleting an entry drops that file from every receipt holding it.
    public func deleteReceiptOriginals(ids: [EntityID]) throws {
        return try withFiles {
            let hashes = try writer.write { db in
                let hashes = try String.fetchAll(db, sql: "SELECT DISTINCT originalHash FROM receiptPage WHERE originalHash IS NOT NULL AND receiptId IN (\(databaseQuestionMarks(count: ids.count)))", arguments: StatementArguments(ids))
                try db.execute(sql: "UPDATE receiptPage SET originalHash = NULL, originalBytes = NULL WHERE originalHash IN (\(databaseQuestionMarks(count: hashes.count)))", arguments: StatementArguments(hashes))
                return hashes
            }
            try removeUnreferencedBlobs(hashes)
        }
    }

    private func photos() throws -> [(StoredPhoto, ConversationSource)] {
        try writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT i.id, i.byteCount, i.createdAt, \(Self.photoSourceSQL) AS source FROM messageImage i
                JOIN message m ON m.id = i.messageId JOIN conversation c ON c.id = m.conversationId WHERE i.removedAt IS NULL
                """)
        }.map { (StoredPhoto(id: $0["id"], byteCount: $0["byteCount"], createdAt: $0["createdAt"]), ConversationSource(rawValue: $0["source"]) ?? .local) }
    }

    private func hasFile(_ id: EntityID) -> Bool {
        FileManager.default.fileExists(atPath: MessageImageFile.url(attachmentDirectory, id.description).path)
    }

    private func removeFile(_ id: EntityID) throws {
        let url = MessageImageFile.url(attachmentDirectory, id.description)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
        try markFilesChanged()
    }

    static func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
}
