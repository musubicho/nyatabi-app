import CryptoKit
import Foundation
import GRDB
import LedgerDomain

public struct MessagePhoto: Sendable {
    public let id: EntityID
    public let data: Data?
    public let removed: Bool
}

struct StoredImage {
    let id: EntityID
    let mimeType: String
    let byteCount: Int
    let sha256: String
}

enum MessageImageFile {
    static func url(_ directory: URL, _ id: String) -> URL { directory.appendingPathComponent(id) }

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    static func write(_ directory: URL, id: String, data: Data) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url(directory, id), options: .atomic)
    }

    static func read(_ db: Database, _ directory: URL, id: String) throws -> Data? {
        guard let row = try Row.fetchOne(db, sql: "SELECT byteCount, sha256 FROM messageImage WHERE id = ? AND removedAt IS NULL", arguments: [id]) else { return nil }
        let data = try Data(contentsOf: url(directory, id))
        guard data.count == row["byteCount"] as Int, sha256(data) == row["sha256"] as String else { throw AgentStoreError.invalidMessage }
        return data
    }
}

extension LedgerStore {
    func storeImages(_ images: [AgentImage]) throws -> [StoredImage] {
        var stored: [StoredImage] = []
        do {
            for image in images {
                let id = image.id ?? EntityID()
                try MessageImageFile.write(attachmentDirectory, id: id.description, data: image.data)
                stored.append(StoredImage(id: id, mimeType: image.mimeType, byteCount: image.data.count, sha256: MessageImageFile.sha256(image.data)))
            }
        } catch {
            removeImages(stored)
            throw error
        }
        return stored
    }

    func removeImages(_ images: [StoredImage]) {
        for image in images { try? FileManager.default.removeItem(at: MessageImageFile.url(attachmentDirectory, image.id.description)) }
    }

    func withStoredImages<T>(_ images: [AgentImage], _ body: ([StoredImage]) throws -> T) throws -> T {
        return try withFiles {
            let stored = try storeImages(images)
            do { return try body(stored) } catch {
                removeImages(stored)
                throw error
            }
        }
    }

    static func insertImage(_ db: Database, _ image: StoredImage, messageId: EntityID, at date: Date) throws {
        try db.execute(sql: "INSERT INTO messageImage (id, messageId, mimeType, byteCount, sha256, createdAt) VALUES (?, ?, ?, ?, ?, ?)",
                       arguments: [image.id.description, messageId.description, image.mimeType, image.byteCount, image.sha256, date])
    }

    static func messageImages(_ db: Database, _ directory: URL, messageId: EntityID) throws -> [AgentImage] {
        try Row.fetchAll(db, sql: "SELECT id, mimeType FROM messageImage WHERE messageId = ? AND removedAt IS NULL ORDER BY rowid", arguments: [messageId.description]).map { row in
            let id: EntityID = row["id"]
            guard let data = try MessageImageFile.read(db, directory, id: id.description) else { throw AgentStoreError.invalidMessage }
            return AgentImage(mimeType: row["mimeType"], data: data, id: id)
        }
    }

    public func messageImages(messageId: EntityID) throws -> [Data] {
        try writer.read { try Self.messageImages($0, attachmentDirectory, messageId: messageId).map(\.data) }
    }

    public func messagePhotos(messageId: EntityID) throws -> [MessagePhoto] {
        return try withFiles {
            try writer.read { db in
                try Row.fetchAll(db, sql: "SELECT id, removedAt FROM messageImage WHERE messageId = ? ORDER BY rowid", arguments: [messageId.description]).map { row in
                    let id: EntityID = row["id"]
                    if (row["removedAt"] as Date?) != nil { return MessagePhoto(id: id, data: nil, removed: true) }
                    let url = MessageImageFile.url(attachmentDirectory, id.description)
                    guard FileManager.default.fileExists(atPath: url.path) else { return MessagePhoto(id: id, data: nil, removed: false) }
                    guard let data = try? MessageImageFile.read(db, attachmentDirectory, id: id.description) else {
                        try? FileManager.default.removeItem(at: url)
                        return MessagePhoto(id: id, data: nil, removed: false)
                    }
                    let opened = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    if opened < Date().addingTimeInterval(-86_400) { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path) }
                    return MessagePhoto(id: id, data: data, removed: false)
                }
            }
        }
    }

    public func saveDownloadedImage(id: EntityID, data: Data) throws {
        return try withFiles {
            try writer.read { db in
                guard let row = try Row.fetchOne(db, sql: "SELECT byteCount, sha256 FROM messageImage WHERE id = ? AND removedAt IS NULL", arguments: [id.description]),
                      data.count == row["byteCount"] as Int, MessageImageFile.sha256(data) == row["sha256"] as String else { throw AgentStoreError.invalidMessage }
            }
            try MessageImageFile.write(attachmentDirectory, id: id.description, data: data)
            try markFilesChanged()
        }
    }

    public func deleteImages(ids: [EntityID]) throws {
        return try withFiles {
            try writer.write { db in
                for id in ids { try db.execute(sql: "UPDATE messageImage SET removedAt = ? WHERE id = ?", arguments: [Date(), id.description]) }
            }
            for id in ids { try? FileManager.default.removeItem(at: MessageImageFile.url(attachmentDirectory, id.description)) }
        }
    }

    public func messageImageData(id: EntityID) throws -> Data? {
        guard FileManager.default.fileExists(atPath: MessageImageFile.url(attachmentDirectory, id.description).path) else { return nil }
        return try writer.read { try MessageImageFile.read($0, attachmentDirectory, id: id.description) }
    }

    // Files are written before their row commits, so only run this while nothing else can be mid-write.
    func sweepImageFiles() throws {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: attachmentDirectory.path) else { return }
        let referenced = Set(try writer.read { try String.fetchAll($0, sql: "SELECT CAST(id AS TEXT) FROM messageImage WHERE removedAt IS NULL") })
        for name in names where !referenced.contains(name) {
            try? FileManager.default.removeItem(at: MessageImageFile.url(attachmentDirectory, name))
        }
    }
}
