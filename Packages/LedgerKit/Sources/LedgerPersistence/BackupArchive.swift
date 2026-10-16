import CryptoKit
import Foundation
import GRDB
import LedgerDomain

public enum BackupError: LocalizedError, CustomNSError, Sendable {
    // Codes reach exported diagnostics. Append new reasons; never renumber.
    public enum Reason: Int, Sendable {
        case manifestFields = 1, manifestFile, manifestFiles, packageRoot, fileDigest
        case integrity, foreignKey, migrations, ledgerCount, expenseCount
        case layoutUnreadable, layoutTooManyFiles, layoutSymlink, layoutUnexpectedFile, layoutMissingFile
        case receiptImage, receiptOriginal, receiptThumbnail, blobName, legacyReceipt
        case attachmentMismatch, attachmentMissing
        case destinationExists, notRegularFile, packageExists, packageUnreadable, packagePath, journalMode
        case notPending, coordination, groupPhoto
    }

    case invalid(Reason), unsupported, missingFile(String), insufficientSpace, storeClosed, otherAccount

    public static var errorDomain: String { "LedgerPersistence.BackupError" }

    public var errorCode: Int {
        switch self {
        case .invalid(let reason): 1000 + reason.rawValue
        case .unsupported: 1
        case .missingFile: 2
        case .insufficientSpace: 3
        case .storeClosed: 4
        case .otherAccount: 5
        }
    }

    public var errorDescription: String? {
        switch self {
        case .invalid: String(localized: "This backup is incomplete or damaged. Your current data has not been replaced.", bundle: .module)
        case .unsupported: String(localized: "This backup uses a different data format. Update Nyatabi and try again.", bundle: .module)
        case .missingFile: String(localized: "A photo stored only on this device is missing or damaged. The backup could not be completed.", bundle: .module)
        case .insufficientSpace: String(localized: "There isn't enough space on this device to safely prepare the backup.", bundle: .module)
        case .storeClosed: String(localized: "The data store is being restored. Please try again when it finishes.", bundle: .module)
        case .otherAccount: String(localized: "Sign in to the Nyatabi account that created this backup before restoring it.", bundle: .module)
        }
    }
}

public struct BackupManifest: Codable, Sendable, Identifiable, Equatable {
    public struct File: Codable, Sendable, Equatable {
        public var path: String
        public var size: Int64
        public var sha256: String
    }
    public var format: Int = 1
    public var id: UUID
    public var createdAt: Date
    public var appVersion: String
    public var deviceId: UUID
    public var deviceName: String
    public var actorId: String
    public var accountId: String?
    public var migrations: [String]
    public var revision: Int64
    public var ledgerCount: Int
    public var expenseCount: Int
    public var missingCloudImages: Int
    public var omittedFiles: [String]
    public var files: [File]
    public var byteCount: Int64 { files.reduce(0) { $0 + $1.size } }
}

// Immutable, self-contained document packages. Never opens the working database in iCloud.
public enum BackupArchive {
    public static let pathExtension = "nyatabi-backup"
    // Bounded imports: raise these only alongside streaming/space acceptance tests for larger archives.
    public static let maximumBytes: Int64 = 10_000_000_000
    public static let maximumFiles = 100_000

    public static func manifest(at package: URL) throws -> BackupManifest {
        try regularFile(package.appendingPathComponent("manifest.json"), maximum: 16_000_000)
        let value = try JSONDecoder().decode(BackupManifest.self, from: Data(contentsOf: package.appendingPathComponent("manifest.json")))
        guard value.format == 1 else { throw BackupError.unsupported }
        guard value.files.count <= maximumFiles, value.ledgerCount >= 0, value.expenseCount >= 0,
              value.missingCloudImages >= 0, value.omittedFiles.count <= maximumFiles,
              EntityID(value.actorId) != nil, value.deviceName.count <= 256,
              Set(value.files.map(\.path)).count == value.files.count else { throw BackupError.invalid(.manifestFields) }
        var total: Int64 = 0
        for file in value.files {
            guard allowedPath(file.path), file.size >= 0, file.size <= maximumBytes - total,
                  file.sha256.count == 64, file.sha256.allSatisfy({ $0.isHexDigit }) else { throw BackupError.invalid(.manifestFile) }
            total += file.size
        }
        guard value.files.contains(where: { $0.path == "ledger.sqlite" }), value.omittedFiles.allSatisfy(allowedPath),
              Set(value.omittedFiles).count == value.omittedFiles.count,
              Set(value.omittedFiles).isDisjoint(with: value.files.map(\.path)) else { throw BackupError.invalid(.manifestFiles) }
        return value
    }

    public static func validate(at package: URL, accountId: String? = nil, checkAccount: Bool = false) throws -> BackupManifest {
        let root = try package.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard root.isDirectory == true, root.isSymbolicLink != true else { throw BackupError.invalid(.packageRoot) }
        let value = try manifest(at: package)
        if checkAccount, let source = value.accountId, source != accountId { throw BackupError.otherAccount }
        try verifyLayout(of: package, value)
        for file in value.files {
            let url = package.appendingPathComponent(file.path)
            try regularFile(url, maximum: file.size)
            guard try size(url) == file.size, try digest(url) == file.sha256 else { throw BackupError.invalid(.fileDigest) }
        }
        var configuration = Configuration()
        configuration.readonly = true
        let db = try DatabaseQueue(path: package.appendingPathComponent("ledger.sqlite").path, configuration: configuration)
        defer { try? db.close() }
        try db.read { db in
            guard try String.fetchOne(db, sql: "PRAGMA integrity_check") == "ok" else { throw BackupError.invalid(.integrity) }
            guard try Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil else { throw BackupError.invalid(.foreignKey) }
            guard try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier") == value.migrations else {
                throw BackupError.invalid(.migrations)
            }
            guard try Int.fetchOne(db, sql: "SELECT count(*) FROM ledger WHERE deletedAt IS NULL") == value.ledgerCount else { throw BackupError.invalid(.ledgerCount) }
            guard try Int.fetchOne(db, sql: "SELECT count(*) FROM expense WHERE deletedAt IS NULL") == value.expenseCount else { throw BackupError.invalid(.expenseCount) }
            guard try !Migrations.migrator(attachmentDirectory: package.appendingPathComponent("Attachments")).hasBeenSuperseded(db),
                  value.migrations.contains("backup-v1") else { throw BackupError.unsupported }
            let files = Dictionary(uniqueKeysWithValues: value.files.map { ($0.path, $0) })
            try verifyReceiptFiles(db, value, files)
            try verifyAttachmentFiles(db, value, files)
            if value.migrations.contains("group-photos-local-v1") {
                for row in try Row.fetchAll(db, sql: "SELECT sha256 AS hash, imageBytes AS bytes FROM groupPhoto WHERE removedAt IS NULL AND imageBytes > 0 UNION ALL SELECT thumbnailSha256, thumbnailBytes FROM groupPhoto WHERE removedAt IS NULL AND thumbnailBytes > 0") {
                    let hash: String = row["hash"]
                    guard let file = files["Blobs/\(hash)"], file.sha256 == hash, file.size == row["bytes"] as Int64 else { throw BackupError.invalid(.groupPhoto) }
                }
            }
        }
        return value
    }

    private static func verifyLayout(of package: URL, _ value: BackupManifest) throws {
        let paths = Set(value.files.map(\.path) + ["manifest.json"])
        var found: Set<String> = []
        // URL enumerators resolve /var to /private/var on device, so trimming package.path breaks. Path enumerators yield relative paths.
        guard let items = FileManager.default.enumerator(atPath: package.path) else { throw BackupError.invalid(.layoutUnreadable) }
        var count = 0
        for case let path as String in items {
            try Task.checkCancellation()
            count += 1
            guard count <= maximumFiles * 3 else { throw BackupError.invalid(.layoutTooManyFiles) }
            let properties = try package.appendingPathComponent(path).resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey])
            guard properties.isSymbolicLink != true else { throw BackupError.invalid(.layoutSymlink) }
            if properties.isDirectory == true { continue }
            guard properties.isRegularFile == true, paths.contains(path) else { throw BackupError.invalid(.layoutUnexpectedFile) }
            found.insert(path)
        }
        guard found == paths else { throw BackupError.invalid(.layoutMissingFile) }
    }

    private static func verifyReceiptFiles(_ db: Database, _ value: BackupManifest, _ files: [String: BackupManifest.File]) throws {
        if value.migrations.contains("receipt-blobs-v1") {
            for row in try Row.fetchAll(db, sql: "SELECT imageHash, originalHash FROM receiptPage") {
                let image: String = row["imageHash"], original: String? = row["originalHash"]
                guard files["Blobs/\(image)"] != nil else { throw BackupError.invalid(.receiptImage) }
                if let original { guard files["Blobs/\(original)"] != nil || value.omittedFiles.contains("Blobs/\(original)") else { throw BackupError.invalid(.receiptOriginal) } }
            }
            if value.migrations.contains("receipt-page-thumbnail-v1") {
                for thumbnail in try String.fetchAll(db, sql: "SELECT thumbnailHash FROM receiptPage WHERE thumbnailHash IS NOT NULL") {
                    guard files["Blobs/\(thumbnail)"] != nil || value.omittedFiles.contains("Blobs/\(thumbnail)") else { throw BackupError.invalid(.receiptThumbnail) }
                }
            }
            guard files.values.allSatisfy({ !$0.path.hasPrefix("Blobs/") || $0.path == "Blobs/\($0.sha256)" }) else { throw BackupError.invalid(.blobName) }
        } else {
            for id in try EntityID.fetchAll(db, sql: "SELECT receiptId FROM receiptFile") {
                guard files["Receipts/\(id.description)/image.jpg"] != nil else { throw BackupError.invalid(.legacyReceipt) }
            }
        }
    }

    private static func verifyAttachmentFiles(_ db: Database, _ value: BackupManifest, _ files: [String: BackupManifest.File]) throws {
        for row in try Row.fetchAll(db, sql: "SELECT i.id, i.byteCount, i.sha256, c.source = 'cloud' AND m.agentRunId IS NOT NULL AS remote FROM messageImage i JOIN message m ON m.id = i.messageId JOIN conversation c ON c.id = m.conversationId WHERE i.removedAt IS NULL") {
            let path = "Attachments/\((row["id"] as EntityID).description)"
            if let file = files[path] {
                guard file.size == row["byteCount"] as Int64, file.sha256 == row["sha256"] as String else { throw BackupError.invalid(.attachmentMismatch) }
            } else {
                guard row["remote"] as Bool, value.omittedFiles.contains(path) else { throw BackupError.invalid(.attachmentMissing) }
            }
        }
    }

    // Copy before migration/sanitization. The user's backup stays immutable.
    public static func prepareRestore(from package: URL, to destination: URL, accountId: String?, actorId: EntityID) throws -> BackupManifest {
        let value = try validate(at: package, accountId: accountId, checkAccount: true)
        try requireSpace(at: destination.deletingLastPathComponent(), bytes: value.byteCount * 2)
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw BackupError.invalid(.destinationExists) }
        try FileManager.default.copyItem(at: package, to: destination)
        do {
            _ = try validate(at: destination, accountId: accountId, checkAccount: true)
            var config = Configuration()
            config.foreignKeysEnabled = true
            let queue = try DatabaseQueue(path: destination.appendingPathComponent("ledger.sqlite").path, configuration: config)
            do {
                try Migrations.migrator(attachmentDirectory: destination.appendingPathComponent("Attachments"), receiptDirectory: destination.appendingPathComponent("Receipts"),
                                        blobDirectory: destination.appendingPathComponent("Blobs")).migrate(queue)
                try queue.write { db in
                    try sanitize(db)
                    if value.accountId == nil, value.migrations.contains("group-photos-local-v1") {
                        try db.execute(sql: "UPDATE groupPhoto SET owner = ? WHERE owner = ?", arguments: ["device:\(actorId)", "device:\(value.actorId)"])
                    }
                    try db.execute(sql: "UPDATE syncLedger SET cursor = 0, generation = NULL")
                    try LedgerStore.requeueLatest(db, ledgerIds: nil)
                    try db.execute(sql: "INSERT OR IGNORE INTO billingActor (actorId) VALUES (?)", arguments: [actorId.description])
                    // Keep the old author's profile as history and seed the new installation's display name only.
                    try db.execute(sql: "INSERT OR IGNORE INTO profile (actorId, displayName, avatar, updatedAt) SELECT ?, displayName, avatar, updatedAt FROM profile WHERE actorId = ?", arguments: [actorId.description, value.actorId])
                    try db.execute(sql: "INSERT OR REPLACE INTO backupRecovery (id, accountId, actorId) VALUES (1, ?, ?)", arguments: [value.accountId, value.actorId])
                }
                try queue.close()
            } catch { try? queue.close(); throw error }
            try? FileManager.default.removeItem(at: destination.appendingPathComponent("Receipts"))
            try FileManager.default.removeItem(at: destination.appendingPathComponent("manifest.json"))
            return value
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    static func sanitize(_ db: Database) throws {
        try db.execute(sql: """
            UPDATE billingAccess SET proExpiresAt = NULL, lifetime = 0;
            DELETE FROM contextRequest;
            DELETE FROM contextSession;
            DELETE FROM journeyMapCache;
            DELETE FROM backupRecovery;
            UPDATE agentRun SET status = 'interrupted', error = 'interrupted' WHERE status = 'running';
            UPDATE receiptReading SET status = 'failed', error = 'interrupted' WHERE status = 'running';
            UPDATE message SET status = 'failed', error = 'interrupted' WHERE status = 'streaming';
            """)
    }

    static func allowedPath(_ path: String) -> Bool {
        if path == "ledger.sqlite" { return true }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        if parts.count == 2, parts[0] == "Blobs" { return BlobStore.isHash(String(parts[1])) }
        guard parts.count >= 2 else { return false }
        let name = parts[0] == "Attachments" && parts.count == 2 && parts[1].hasSuffix(".thumb") ? parts[1].dropLast(6) : parts[1]
        guard !name.isEmpty, name.allSatisfy({ $0.isASCII && $0.isNumber }), EntityID(String(name)) != nil else { return false }
        return (parts.count == 2 && parts[0] == "Attachments") ||
            (parts.count == 3 && parts[0] == "Receipts" && ReceiptPage.fileNames.contains(String(parts[2])))
    }

    static func regularFile(_ url: URL, maximum: Int64) throws {
        let properties = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard properties.isRegularFile == true, properties.isSymbolicLink != true,
              let size = properties.fileSize, size >= 0, Int64(size) <= maximum else { throw BackupError.invalid(.notRegularFile) }
    }

    static func size(_ url: URL) throws -> Int64 {
        Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
    }

    static func digest(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func requireSpace(at directory: URL, bytes: Int64) throws {
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: directory.path)
        guard bytes >= 0, let free = attributes[.systemFreeSize] as? NSNumber,
              free.int64Value > 64_000_000, bytes < free.int64Value - 64_000_000 else { throw BackupError.insufficientSpace }
    }
}

extension LedgerStore {
    public func backupRecoveryPending() throws -> Bool {
        try writer.read { try Bool.fetchOne($0, sql: "SELECT EXISTS(SELECT 1 FROM backupRecovery WHERE verified = 0)") ?? false }
    }

    // Called only after normal account/device authentication. Historical authors do not grant relay membership.
    public func backupAuthors(accountId: String) throws -> [EntityID] {
        try writer.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT accountId, actorId FROM backupRecovery WHERE id = 1") else { return [] }
            if let source = row["accountId"] as String?, source != accountId { throw BackupError.otherAccount }
            let authors = try EntityID.fetchAll(db, sql: "SELECT actorId FROM billingActor")
            return authors
        }
    }

    @discardableResult
    public func finishBackupRecovery(accountId: String) throws -> [EntityID] {
        let authors = try backupAuthors(accountId: accountId)
        try writer.write { try $0.execute(sql: "UPDATE backupRecovery SET verified = 1") }
        return authors
    }

    public func backupRevision() throws -> Int64 {
        try writer.read { try Int64.fetchOne($0, sql: "SELECT revision FROM backupRevision WHERE id = 1") ?? 0 }
    }

    func markFilesChanged() throws {
        try writer.write { try $0.execute(sql: "UPDATE backupRevision SET revision = revision + 1 WHERE id = 1") }
    }

    public func makeBackup(at package: URL, deviceId: UUID, deviceName: String, appVersion: String, accountId: String?) throws -> BackupManifest {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: package.path) else { throw BackupError.invalid(.packageExists) }
        try manager.createDirectory(at: package, withIntermediateDirectories: true)
        do {
            let origin = BackupOrigin(deviceId: deviceId, deviceName: deviceName, appVersion: appVersion, accountId: accountId)
            var value = try withFiles { try captureSnapshot(at: package, origin: origin) }
            // The lock protects the captured file set, not slow hashing or iCloud upload.
            guard let items = manager.enumerator(atPath: package.path) else { throw BackupError.invalid(.packageUnreadable) }
            for case let path as String in items {
                let url = package.appendingPathComponent(path)
                guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
                guard BackupArchive.allowedPath(path) else { throw BackupError.invalid(.packagePath) }
                value.files.append(.init(path: path, size: try BackupArchive.size(url), sha256: try BackupArchive.digest(url)))
            }
            value.files.sort { $0.path < $1.path }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(value).write(to: package.appendingPathComponent("manifest.json"), options: .atomic)
            _ = try BackupArchive.validate(at: package)
            return value
        } catch {
            try? manager.removeItem(at: package)
            throw error
        }
    }

    private func captureSnapshot(at package: URL, origin: BackupOrigin) throws -> BackupManifest {
        let manager = FileManager.default
        var bytes = manager.fileExists(atPath: writer.path) ? try BackupArchive.size(URL(fileURLWithPath: writer.path)) : 0
        for directory in [blobDirectory, attachmentDirectory] {
            let items = manager.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
            while let file = items?.nextObject() as? URL {
                let info = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                if info.isRegularFile == true { bytes += Int64(info.fileSize ?? 0) }
            }
        }
        guard bytes <= BackupArchive.maximumBytes else { throw BackupError.insufficientSpace }
        try BackupArchive.requireSpace(at: package, bytes: bytes + 64_000_000)
        let target = try DatabaseQueue(path: package.appendingPathComponent("ledger.sqlite").path)
        defer { try? target.close() }
        try writer.backup(to: target)
        var copier = BackupCopier(package: package)
        let snapshot = try target.write { db in
            let revision = try Int64.fetchOne(db, sql: "SELECT revision FROM backupRevision WHERE id = 1") ?? 0
            try db.execute(sql: "DELETE FROM groupPhoto WHERE owner <> ?", arguments: [origin.accountId ?? "device:\(actorId.description)"])
            try copyAttachments(db, &copier)
            try copyBlobs(db, &copier)
            try BackupArchive.sanitize(db)
            return BackupManifest(id: UUID(), createdAt: Date(), appVersion: origin.appVersion, deviceId: origin.deviceId, deviceName: origin.deviceName,
                                  actorId: actorId.description, accountId: origin.accountId,
                                  migrations: try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations ORDER BY identifier"), revision: revision,
                                  ledgerCount: try Int.fetchOne(db, sql: "SELECT count(*) FROM ledger WHERE deletedAt IS NULL") ?? 0,
                                  expenseCount: try Int.fetchOne(db, sql: "SELECT count(*) FROM expense WHERE deletedAt IS NULL") ?? 0,
                                  missingCloudImages: copier.missingCloud, omittedFiles: copier.omitted, files: [])
        }
        // The online backup inherits WAL mode. Fold it into one portable database before hashing.
        try target.writeWithoutTransaction { db in
            _ = try db.checkpoint(.truncate)
            guard try String.fetchOne(db, sql: "PRAGMA journal_mode = DELETE") == "delete" else { throw BackupError.invalid(.journalMode) }
        }
        try target.close()
        for suffix in ["-wal", "-shm"] {
            let sidecar = package.appendingPathComponent("ledger.sqlite" + suffix)
            if manager.fileExists(atPath: sidecar.path) { try manager.removeItem(at: sidecar) }
        }
        return snapshot
    }

    private func copyAttachments(_ db: Database, _ copier: inout BackupCopier) throws {
        let photos = try Row.fetchAll(db, sql: """
            SELECT i.id, i.byteCount, i.sha256, c.source = 'cloud' AND m.agentRunId IS NOT NULL AS remote
            FROM messageImage i JOIN message m ON m.id = i.messageId JOIN conversation c ON c.id = m.conversationId
            WHERE i.removedAt IS NULL
            """)
        for row in photos {
            let id: EntityID = row["id"], remote: Bool = row["remote"]
            let path = "Attachments/\(id.description)"
            try copier.copy(attachmentDirectory.appendingPathComponent(id.description), path: path, optional: remote)
            let thumbnail = MessageImageFile.thumbnailURL(attachmentDirectory, id.description)
            if FileManager.default.fileExists(atPath: thumbnail.path) { try copier.copy(thumbnail, path: "\(path).thumb", optional: false) }
            let url = copier.package.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: url.path) {
                guard try BackupArchive.size(url) == row["byteCount"] as Int64,
                      try BackupArchive.digest(url) == row["sha256"] as String else { throw BackupError.missingFile(path) }
            } else { copier.missingCloud += 1 }
        }
    }

    private func copyBlobs(_ db: Database, _ copier: inout BackupCopier) throws {
        for row in try Row.fetchAll(db, sql: "SELECT imageHash AS hash, 0 AS optional FROM receiptPage UNION SELECT originalHash, 1 FROM receiptPage WHERE originalHash IS NOT NULL UNION SELECT thumbnailHash, 1 FROM receiptPage WHERE thumbnailHash IS NOT NULL UNION SELECT sha256, 0 FROM groupPhoto WHERE removedAt IS NULL AND imageBytes > 0 UNION SELECT thumbnailSha256, 0 FROM groupPhoto WHERE removedAt IS NULL AND thumbnailBytes > 0 ORDER BY optional") {
            let hash: String = row["hash"], path = "Blobs/\(hash)"
            guard !FileManager.default.fileExists(atPath: copier.package.appendingPathComponent(path).path) else { continue }
            try copier.copy(blobDirectory.appendingPathComponent(hash), path: path, optional: row["optional"])
        }
    }
}

extension BackupArchive {
    public static func automaticBackupIsDue(lastCreatedAt: Date?, lastRevision: Int64?, revision: Int64?, now: Date = Date()) -> Bool {
        guard let lastCreatedAt else { return true }
        return revision != lastRevision && now.timeIntervalSince(lastCreatedAt) >= 86_400
    }
}

private struct BackupOrigin {
    let deviceId: UUID
    let deviceName: String
    let appVersion: String
    let accountId: String?
}

private struct BackupCopier {
    let package: URL
    var omitted: [String] = []
    var missingCloud = 0

    mutating func copy(_ source: URL, path: String, optional: Bool) throws {
        let manager = FileManager.default
        try Task.checkCancellation()
        guard manager.fileExists(atPath: source.path) else {
            guard optional else { throw BackupError.missingFile(path) }
            omitted.append(path)
            return
        }
        try BackupArchive.regularFile(source, maximum: BackupArchive.maximumBytes)
        let destination = package.appendingPathComponent(path)
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.copyItem(at: source, to: destination)
    }
}
