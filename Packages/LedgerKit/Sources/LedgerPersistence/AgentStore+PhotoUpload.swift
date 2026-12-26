import Foundation
import GRDB
import LedgerDomain

// Photos saved before uploads were tracked have no state and count as uploaded.
public enum PhotoUploadState: Equatable, Sendable {
    case uploaded, pending, failed(String?)

    init(state: String?, error: String?) {
        switch state {
        case "pending": self = .pending
        case "failed": self = .failed(error)
        default: self = .uploaded
        }
    }
}

public struct PhotoUpload: Sendable, Equatable {
    public let id: EntityID
    public let sha256: String
    public let mimeType: String
}

// A cloud turn with photos starts only once the relay has every photo, so a failed upload stops at its message instead of the reply.
extension LedgerStore {
    public func beginPhotoMessage(conversationId: EntityID, text: String, images: [AgentImage], files: [AgentFile] = [], places: [Candidate] = [],
                                  sources: [SharedSource] = []) throws -> EntityID {
        guard !images.isEmpty else { throw AgentStoreError.invalidMessage(.emptyMessage) }
        return try beginMessage(conversationId: conversationId, text: text, images: images, files: files, places: places, sources: sources, uploading: true)
    }

    // A message sent while the AI consent check is still running: it shows in the chat at once, and its turn starts once the check allows it.
    // Its photos go to the model inline (local AI); a cloud turn holds them with beginPhotoMessage instead.
    public func beginHeldMessage(conversationId: EntityID, text: String, images: [AgentImage], files: [AgentFile] = [], places: [Candidate] = [],
                                 sources: [SharedSource] = []) throws -> EntityID {
        guard !images.isEmpty || !files.isEmpty || !places.isEmpty || !sources.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AgentStoreError.invalidMessage(.emptyMessage)
        }
        return try beginMessage(conversationId: conversationId, text: text, images: images, files: files, places: places, sources: sources, uploading: false)
    }

    // False while a user message is held (photos uploading, consent pending, or declined): no turn has started for it.
    public func hasTurn(messageId: EntityID) throws -> Bool {
        try writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM agentRun WHERE userMessageId = ?", arguments: [messageId.description]) ?? 0 > 0 }
    }

    // The consent check was declined before the upload began; the photos then offer Try Again like any failed upload.
    public func failPendingPhotos(messageId: EntityID) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE messageImage SET uploadState = 'failed', uploadError = NULL WHERE messageId = ? AND uploadState = 'pending'",
                           arguments: [messageId.description])
        }
    }

    private func beginMessage(conversationId: EntityID, text: String, images: [AgentImage], files: [AgentFile], places: [Candidate], sources: [SharedSource],
                              uploading: Bool) throws -> EntityID {
        let attachments = try MessageAttachments(places: places, sources: sources)
        let files = try MessageFiles.validate(files)
        return try withStoredImages(images) { stored in try writer.write { db in
            try Self.requireIdle(db, conversationId)
            // Older conversations import their history once; it must happen before this message exists, or the message is imported too.
            try Self.importAgentHistory(db, conversationId)
            let now = Date()
            let user = Message(id: EntityID(), conversationId: conversationId, role: .user, text: text,
                               status: .complete, createdAt: now, updatedAt: now, payload: try attachments.payload)
            try user.insert(db)
            for image in stored { try Self.insertImage(db, image, messageId: user.id, at: now) }
            for file in files { try MessageFiles.insert(db, file, messageId: user.id, at: now) }
            if uploading {
                try db.execute(sql: "UPDATE messageImage SET uploadState = 'pending' WHERE messageId = ?", arguments: [user.id.description])
            }
            return user.id
        } }
    }

    public func photoUploads(messageId: EntityID) throws -> [PhotoUpload] {
        try writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, sha256, mimeType FROM messageImage WHERE messageId = ? AND removedAt IS NULL AND uploadState IS NOT NULL ORDER BY rowid
                """, arguments: [messageId.description]).map { PhotoUpload(id: $0["id"], sha256: $0["sha256"], mimeType: $0["mimeType"]) }
        }
    }

    public func photoUploadData(imageId: EntityID) throws -> Data? {
        try messageImageData(id: imageId)
    }

    public func markPhotoUploaded(imageId: EntityID) throws {
        try setUpload(imageId: imageId, state: nil, error: nil)
    }

    public func markPhotoFailed(imageId: EntityID, reason: String?) throws {
        try setUpload(imageId: imageId, state: "failed", error: reason)
    }

    public func markPhotosPending(messageId: EntityID) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE messageImage SET uploadState = 'pending', uploadError = NULL WHERE messageId = ? AND uploadState = 'failed'",
                           arguments: [messageId.description])
        }
    }

    // Uploads run in memory; one still pending at launch was cut off when the app quit.
    public func failInterruptedUploads() throws {
        try writer.write { try $0.execute(sql: "UPDATE messageImage SET uploadState = 'failed' WHERE uploadState = 'pending'") }
    }

    public func startUploadedTurn(conversationId: EntityID, userMessageId: EntityID) throws -> PreparedAgentRun {
        let directory = attachmentDirectory
        return try writer.write { db in
            try Self.requireIdle(db, conversationId)
            guard let user = try Message.fetchOne(db, key: userMessageId.description), user.conversationId == conversationId, user.role == .user,
                  try EntityID.fetchOne(db, sql: "SELECT id FROM message WHERE conversationId = ? AND role = 'user' ORDER BY createdAt DESC, id DESC LIMIT 1",
                                        arguments: [conversationId.description]) == userMessageId else { throw AgentStoreError.cannotResume(.restartNotLatest) }
            guard try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM agentRun WHERE userMessageId = ?", arguments: [userMessageId.description]) == 0 else {
                throw AgentStoreError.invalidMessage(.messageAlreadySent)
            }
            let images = try Row.fetchAll(db, sql: """
                SELECT id, mimeType, uploadState FROM messageImage WHERE messageId = ? AND removedAt IS NULL ORDER BY rowid
                """, arguments: [userMessageId.description])
            guard images.allSatisfy({ ($0["uploadState"] as String?) == nil }) else { throw AgentStoreError.invalidMessage(.photosNotUploaded) }
            let attachments = try MessageAttachments.decode(user.payload)
            guard !images.isEmpty || !attachments.isEmpty || !user.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AgentStoreError.invalidMessage(.emptyMessage)
            }
            try Self.importAgentHistory(db, conversationId)
            let history = try Self.contextEntries(Self.transcript(db, conversationId))
            guard try Self.pendingCalls(history).isEmpty else { throw AgentStoreError.needsRecovery }
            return try Self.startRun(db, directory, user, images: images.map { (id: $0["id"], mimeType: $0["mimeType"]) }, history: history)
        }
    }

    public func dropFailedPhotos(messageId: EntityID) throws {
        try withFiles {
            let dropped = try writer.write { db in
                let ids = try EntityID.fetchAll(db, sql: "SELECT id FROM messageImage WHERE messageId = ? AND uploadState = 'failed' AND removedAt IS NULL",
                                                arguments: [messageId.description])
                try db.execute(sql: "UPDATE messageImage SET removedAt = ?, uploadState = NULL, uploadError = NULL WHERE messageId = ? AND uploadState = 'failed'",
                               arguments: [Date(), messageId.description])
                return ids
            }
            for id in dropped { removeFiles(id) }
        }
    }

    // A message whose turn never started reached no one, so it goes without a trace.
    public func deleteUnsentMessage(messageId: EntityID) throws {
        try withFiles {
            let ids = try writer.write { db in
                guard try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM agentRun WHERE userMessageId = ?", arguments: [messageId.description]) == 0 else {
                    throw AgentStoreError.invalidMessage(.messageAlreadySent)
                }
                let ids = try EntityID.fetchAll(db, sql: "SELECT id FROM messageImage WHERE messageId = ?", arguments: [messageId.description])
                try db.execute(sql: "DELETE FROM messageImage WHERE messageId = ?", arguments: [messageId.description])
                _ = try Message.deleteOne(db, key: messageId.description)
                return ids
            }
            for id in ids { removeFiles(id) }
        }
    }

    private func setUpload(imageId: EntityID, state: String?, error: String?) throws {
        try writer.write { db in
            try db.execute(sql: "UPDATE messageImage SET uploadState = ?, uploadError = ? WHERE id = ?", arguments: [state, error, imageId.description])
        }
    }
}
