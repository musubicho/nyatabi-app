import CryptoKit
import Foundation
import GRDB
import LedgerDomain

public struct MessagePhoto: Sendable {
    public let id: EntityID
    public let data: Data?
    public let removed: Bool
    public var thumbhash: String?
    public var upload: PhotoUploadState = .uploaded
}

struct StoredImage {
    let id: EntityID
    let mimeType: String
    let byteCount: Int
    let sha256: String
    var thumbnailSha256: String?
    var thumbhash: String?
}

enum MessageImageFile {
    static func url(_ directory: URL, _ id: String) -> URL { directory.appendingPathComponent(id) }
    static func thumbnailURL(_ directory: URL, _ id: String) -> URL { directory.appendingPathComponent("\(id).thumb") }

    static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    static func write(_ directory: URL, id: String, data: Data) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url(directory, id), options: .atomic)
    }

    static func read(_ db: Database, _ directory: URL, id: String) throws -> Data? {
        guard let row = try Row.fetchOne(db, sql: "SELECT byteCount, sha256 FROM messageImage WHERE id = ? AND removedAt IS NULL", arguments: [id]) else { return nil }
        let data = try Data(contentsOf: url(directory, id))
        guard data.count == row["byteCount"] as Int, sha256(data) == row["sha256"] as String else { throw AgentStoreError.invalidMessage(.imageDigest) }
        return data
    }

    static func readThumbnail(_ db: Database, _ directory: URL, id: String) throws -> Data? {
        guard let expected = try String.fetchOne(db, sql: "SELECT thumbnailSha256 FROM messageImage WHERE id = ? AND removedAt IS NULL", arguments: [id]),
              let data = try? Data(contentsOf: thumbnailURL(directory, id)), sha256(data) == expected else { return nil }
        return data
    }

    static func modelData(_ db: Database, _ directory: URL, id: String) throws -> Data? {
        if FileManager.default.fileExists(atPath: url(directory, id).path) { return try read(db, directory, id: id) }
        return try readThumbnail(db, directory, id: id)
    }
}

extension LedgerStore {
    func storeImages(_ images: [AgentImage]) throws -> [StoredImage] {
        var stored: [StoredImage] = []
        do {
            for image in images {
                let id = image.id ?? EntityID()
                try MessageImageFile.write(attachmentDirectory, id: id.description, data: image.data)
                var entry = StoredImage(id: id, mimeType: image.mimeType, byteCount: image.data.count, sha256: MessageImageFile.sha256(image.data))
                if let variants = ImageVariants.make(original: image.data) {
                    try variants.thumbnail.write(to: MessageImageFile.thumbnailURL(attachmentDirectory, id.description), options: .atomic)
                    entry.thumbnailSha256 = MessageImageFile.sha256(variants.thumbnail)
                    entry.thumbhash = variants.thumbhash
                }
                stored.append(entry)
            }
        } catch {
            removeImages(stored)
            throw error
        }
        return stored
    }

    func removeImages(_ images: [StoredImage]) {
        for image in images { removeFiles(image.id) }
    }

    func removeFiles(_ id: EntityID) {
        try? FileManager.default.removeItem(at: MessageImageFile.url(attachmentDirectory, id.description))
        try? FileManager.default.removeItem(at: MessageImageFile.thumbnailURL(attachmentDirectory, id.description))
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
        try db.execute(sql: """
            INSERT INTO messageImage (id, messageId, mimeType, byteCount, sha256, thumbnailSha256, thumbhash, createdAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [image.id.description, messageId.description, image.mimeType, image.byteCount, image.sha256, image.thumbnailSha256, image.thumbhash, date])
    }

    static func messageImages(_ db: Database, _ directory: URL, messageId: EntityID) throws -> [AgentImage] {
        try Row.fetchAll(db, sql: "SELECT id, mimeType FROM messageImage WHERE messageId = ? AND removedAt IS NULL ORDER BY rowid", arguments: [messageId.description]).map { row in
            let id: EntityID = row["id"]
            guard let data = try MessageImageFile.read(db, directory, id: id.description) else { throw AgentStoreError.invalidMessage(.imageMissing) }
            return AgentImage(mimeType: row["mimeType"], data: data, id: id)
        }
    }

    public func messageImages(messageId: EntityID) throws -> [Data] {
        try writer.read { try Self.messageImages($0, attachmentDirectory, messageId: messageId).map(\.data) }
    }

    public func messagePhotos(messageId: EntityID) throws -> [MessagePhoto] {
        return try withFiles {
            try writer.read { db in
                try Row.fetchAll(db, sql: "SELECT id, removedAt, thumbhash, uploadState, uploadError FROM messageImage WHERE messageId = ? ORDER BY rowid",
                                 arguments: [messageId.description]).map { row in
                    let id: EntityID = row["id"], thumbhash: String? = row["thumbhash"]
                    if (row["removedAt"] as Date?) != nil { return MessagePhoto(id: id, data: nil, removed: true) }
                    var photo = try photo(db, id, thumbhash)
                    photo.upload = PhotoUploadState(state: row["uploadState"], error: row["uploadError"])
                    return photo
                }
            }
        }
    }

    private func photo(_ db: Database, _ id: EntityID, _ thumbhash: String?) throws -> MessagePhoto {
        if let thumbnail = try MessageImageFile.readThumbnail(db, attachmentDirectory, id: id.description) {
            return MessagePhoto(id: id, data: thumbnail, removed: false, thumbhash: thumbhash)
        }
        let url = MessageImageFile.url(attachmentDirectory, id.description)
        guard FileManager.default.fileExists(atPath: url.path) else { return MessagePhoto(id: id, data: nil, removed: false, thumbhash: thumbhash) }
        guard let data = try? MessageImageFile.read(db, attachmentDirectory, id: id.description) else {
            try? FileManager.default.removeItem(at: url)
            return MessagePhoto(id: id, data: nil, removed: false, thumbhash: thumbhash)
        }
        let opened = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        if opened < Date().addingTimeInterval(-86_400) { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path) }
        return MessagePhoto(id: id, data: data, removed: false, thumbhash: thumbhash)
    }

    public func deleteImages(ids: [EntityID]) throws {
        return try withFiles {
            try writer.write { db in
                for id in ids {
                    try db.execute(sql: "INSERT OR IGNORE INTO localPhotoDeletion (imageId) VALUES (?)", arguments: [id])
                    try db.execute(sql: "UPDATE messageImage SET removedAt = ? WHERE id = ?", arguments: [Date(), id.description])
                }
            }
            for id in ids { removeFiles(id) }
        }
    }

    public func missingOriginal(imageId: EntityID) throws -> ChatImage? {
        guard !FileManager.default.fileExists(atPath: MessageImageFile.url(attachmentDirectory, imageId.description).path) else { return nil }
        return try writer.read { db in
            try Row.fetchOne(db, sql: "SELECT sha256, mimeType FROM messageImage WHERE id = ? AND removedAt IS NULL", arguments: [imageId.description])
                .map { ChatImage(id: imageId, sha256: $0["sha256"], mimeType: $0["mimeType"]) }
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
        for name in names where !referenced.contains(name.hasSuffix(".thumb") ? String(name.dropLast(6)) : name) {
            try? FileManager.default.removeItem(at: MessageImageFile.url(attachmentDirectory, name))
        }
    }
}
