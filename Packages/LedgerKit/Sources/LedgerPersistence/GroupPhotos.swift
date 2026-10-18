import Foundation
import GRDB
import LedgerDomain

public struct StoredGroupPhoto: Hashable, Sendable {
    public let ledgerId: EntityID
    public let sha256: String
    public let thumbnailSha256: String
    public let byteCount: Int64
    public let createdAt: Date
}

extension LedgerStore {
    public func adoptUnboundGroupPhotos(accountId: String) throws {
        try writer.write { db in
            let owner = "device:\(actorId.description)"
            try db.execute(sql: """
                INSERT INTO groupPhoto (owner, ledgerId, sha256, thumbnailSha256, imageBytes, thumbnailBytes, createdAt, removedAt)
                SELECT ?, ledgerId, sha256, thumbnailSha256, imageBytes, thumbnailBytes, createdAt, removedAt FROM groupPhoto WHERE owner = ?
                ON CONFLICT (owner, ledgerId, sha256) DO UPDATE SET
                    imageBytes = CASE WHEN groupPhoto.removedAt IS NULL THEN MAX(groupPhoto.imageBytes, excluded.imageBytes) ELSE 0 END,
                    thumbnailBytes = CASE WHEN groupPhoto.removedAt IS NULL THEN MAX(groupPhoto.thumbnailBytes, excluded.thumbnailBytes) ELSE 0 END
                """, arguments: [accountId, owner])
            try db.execute(sql: "DELETE FROM groupPhoto WHERE owner = ?", arguments: [owner])
        }
    }

    public func rememberGroupPhoto(owner: String, ledgerId: EntityID, image: GroupImage, at date: Date, restoringDeleted: Bool = false) throws {
        guard BlobStore.isHash(image.sha256), BlobStore.isHash(image.thumb) else { throw AgentStoreError.invalidMessage(.groupPhotoReference) }
        try writer.write { db in
            try db.execute(sql: """
                INSERT INTO groupPhoto (owner, ledgerId, sha256, thumbnailSha256, createdAt) VALUES (?, ?, ?, ?, ?)
                ON CONFLICT (owner, ledgerId, sha256) DO UPDATE SET removedAt = NULL WHERE ?
                """, arguments: [owner, ledgerId, image.sha256, image.thumb, date, restoringDeleted])
        }
    }

    // The account-scoped reference controls access even when two accounts share the same content hash.
    public func groupPhotoFile(owner: String, ledgerId: EntityID, sha256: String) throws -> Data? {
        try withFiles {
            let exists = try writer.read { db in
                try Bool.fetchOne(db, sql: """
                    SELECT EXISTS(SELECT 1 FROM groupPhoto WHERE owner = ? AND ledgerId = ? AND removedAt IS NULL
                        AND ((sha256 = ? AND imageBytes > 0) OR (thumbnailSha256 = ? AND thumbnailBytes > 0)))
                    """, arguments: [owner, ledgerId, sha256, sha256]) ?? false
            }
            guard exists, let data = try? blobs.data(sha256), BlobStore.hash(data) == sha256 else { return nil }
            return data
        }
    }

    public func canReceiveGroupPhoto(owner: String, ledgerId: EntityID, sha256: String) throws -> Bool {
        try writer.read { db in
            try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM groupPhoto WHERE owner = ? AND ledgerId = ? AND removedAt IS NULL
                    AND (sha256 = ? OR thumbnailSha256 = ?))
                """, arguments: [owner, ledgerId, sha256, sha256]) ?? false
        }
    }

    @discardableResult
    public func saveGroupPhotoFile(owner: String, ledgerId: EntityID, sha256: String, data: Data) throws -> Bool {
        guard BlobStore.hash(data) == sha256 else { throw AgentStoreError.invalidMessage(.groupPhotoDigest) }
        return try withFiles {
            try writer.write { db in
                guard try Bool.fetchOne(db, sql: """
                    SELECT EXISTS(SELECT 1 FROM groupPhoto WHERE owner = ? AND ledgerId = ? AND removedAt IS NULL
                        AND (sha256 = ? OR thumbnailSha256 = ?))
                    """, arguments: [owner, ledgerId, sha256, sha256]) == true else { return false }
                if blobs.exists(sha256) { try data.write(to: blobs.url(sha256), options: .atomic) } else { try blobs.put(data) }
                try db.execute(sql: """
                    UPDATE groupPhoto SET imageBytes = CASE WHEN sha256 = ? THEN ? ELSE imageBytes END,
                        thumbnailBytes = CASE WHEN thumbnailSha256 = ? THEN ? ELSE thumbnailBytes END
                    WHERE owner = ? AND ledgerId = ? AND removedAt IS NULL AND (sha256 = ? OR thumbnailSha256 = ?)
                    """, arguments: [sha256, data.count, sha256, data.count, owner, ledgerId, sha256, sha256])
                return true
            }
        }
    }

    // The relay answers 404 only once a copy has expired or been deleted, so asking again on every connect cannot succeed.
    public func markGroupPhotoUnavailable(owner: String, ledgerId: EntityID, sha256: String) throws {
        try writer.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO groupPhotoUnavailable (owner, ledgerId, sha256) VALUES (?, ?, ?)",
                           arguments: [owner, ledgerId, sha256])
        }
    }

    public func isGroupPhotoUnavailable(owner: String, ledgerId: EntityID, sha256: String) throws -> Bool {
        try writer.read { db in
            try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM groupPhotoUnavailable WHERE owner = ? AND ledgerId = ? AND sha256 = ?)",
                              arguments: [owner, ledgerId, sha256]) ?? false
        }
    }

    public func forgetGroupPhotoUnavailable(owner: String, ledgerId: EntityID, hashes: [String]) throws {
        try writer.write { db in
            for hash in hashes {
                try db.execute(sql: "DELETE FROM groupPhotoUnavailable WHERE owner = ? AND ledgerId = ? AND sha256 = ?", arguments: [owner, ledgerId, hash])
            }
        }
    }

    public func storedGroupPhotos(owner: String, includingPending: Bool = false) throws -> [StoredGroupPhoto] {
        try writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT ledgerId, sha256, thumbnailSha256, imageBytes + thumbnailBytes AS byteCount, createdAt FROM groupPhoto
                WHERE owner = ? AND removedAt IS NULL \(includingPending ? "" : "AND imageBytes + thumbnailBytes > 0") ORDER BY createdAt DESC
                """, arguments: [owner]).map {
                StoredGroupPhoto(ledgerId: $0["ledgerId"], sha256: $0["sha256"], thumbnailSha256: $0["thumbnailSha256"],
                                 byteCount: $0["byteCount"], createdAt: $0["createdAt"])
            }
        }
    }

    public func deleteGroupPhotos(owner: String, items: [(ledgerId: EntityID, sha256: String)]) throws {
        try withFiles {
            let hashes = try writer.write { db in
                var hashes: [String] = []
                for item in items {
                    guard let row = try Row.fetchOne(db, sql: "SELECT thumbnailSha256 FROM groupPhoto WHERE owner = ? AND ledgerId = ? AND sha256 = ?",
                                                     arguments: [owner, item.ledgerId, item.sha256]) else { continue }
                    hashes.append(contentsOf: [item.sha256, row["thumbnailSha256"]])
                    try db.execute(sql: "UPDATE groupPhoto SET removedAt = ?, imageBytes = 0, thumbnailBytes = 0 WHERE owner = ? AND ledgerId = ? AND sha256 = ?",
                                   arguments: [clock(), owner, item.ledgerId, item.sha256])
                }
                return hashes
            }
            try removeUnreferencedBlobs(hashes)
        }
    }
}

extension Migrations {
    static func registerGroupPhotos(_ migrator: inout DatabaseMigrator) {
        migrator.registerMigration("group-photos-local-v1") { db in
            try db.execute(sql: """
                CREATE TABLE groupPhoto (
                    owner TEXT NOT NULL, ledgerId INTEGER NOT NULL, sha256 TEXT NOT NULL, thumbnailSha256 TEXT NOT NULL,
                    imageBytes INTEGER NOT NULL DEFAULT 0, thumbnailBytes INTEGER NOT NULL DEFAULT 0,
                    createdAt DATETIME NOT NULL, removedAt DATETIME, PRIMARY KEY (owner, ledgerId, sha256));
                CREATE INDEX groupPhoto_hash ON groupPhoto (sha256);
                CREATE INDEX groupPhoto_thumbnail ON groupPhoto (thumbnailSha256);
                CREATE TABLE localPhotoDeletion (imageId INTEGER PRIMARY KEY NOT NULL);
                """)
            for event in ["INSERT", "UPDATE", "DELETE"] {
                try db.execute(sql: "CREATE TRIGGER backup_groupPhoto_\(event) AFTER \(event) ON groupPhoto BEGIN UPDATE backupRevision SET revision = revision + 1 WHERE id = 1; END")
            }
        }
        migrator.registerMigration("group-photos-unavailable-v1") { db in
            try db.execute(sql: """
                CREATE TABLE groupPhotoUnavailable (
                    owner TEXT NOT NULL, ledgerId INTEGER NOT NULL, sha256 TEXT NOT NULL, PRIMARY KEY (owner, ledgerId, sha256));
                """)
        }
    }
}
