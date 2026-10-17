import CryptoKit
import Foundation
import GRDB

public struct FileSnapshot: Codable, Sendable, Equatable {
    public struct Segment: Codable, Sendable, Hashable {
        public var path: String
        public var table: String
        public var key: String
        public var size: Int64
        public var sha256: String
    }
    public struct Media: Codable, Sendable, Hashable {
        public var path: String
        public var size: Int64
        public var sha256: String
    }
    public struct Placement: Codable, Sendable, Hashable {
        public var path: String
        public var media: String
    }
    public var format = BackupFiles.format
    public var version = 1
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
    public var segments: [Segment]
    public var media: [Media]
    public var placements: [Placement]
    public var byteCount: Int64 { segments.reduce(0) { $0 + $1.size } + media.reduce(0) { $0 + $1.size } }
}

public struct EncodedSnapshot: Sendable {
    public var snapshot: FileSnapshot
    public var files: [String: URL]
}

public enum BackupFiles {
    public static let format = "nyatabi-files"
    static let maximumRows = 2_000
    static let maximumSegmentBytes = 1_000_000

    // Takes a package made by makeBackup, which already captured a consistent, sanitized database and its files.
    // Segments go to `directory` as they are encoded, one table at a time, so memory stays near the largest table.
    public static func encode(package: URL, into directory: URL) throws -> EncodedSnapshot {
        try encode(package: package, validated: BackupArchive.validate(at: package), into: directory)
    }

    public static func encode(package: URL, validated manifest: BackupManifest, into directory: URL) throws -> EncodedSnapshot {
        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: package.appendingPathComponent("ledger.sqlite").path, configuration: configuration)
        defer { try? queue.close() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var segments: [FileSnapshot.Segment] = [], files: [String: URL] = [:]
        try queue.read { db in
            try BackupRows.forEachSegment(db) { body in
                let bytes = try BackupRows.encoder.encode(body)
                let sha = SHA256.hash(data: bytes).hex
                let path = "Records/\(body.table)/\(body.key)/\(sha).json"
                let local = directory.appendingPathComponent("\(sha).json")
                if !FileManager.default.fileExists(atPath: local.path) { try bytes.write(to: local, options: .atomic) }
                segments.append(.init(path: path, table: body.table, key: body.key, size: Int64(bytes.count), sha256: sha))
                files[path] = local
            }
        }
        var media: [String: FileSnapshot.Media] = [:], placements: [FileSnapshot.Placement] = []
        for file in manifest.files where file.path != "ledger.sqlite" {
            let source = package.appendingPathComponent(file.path)
            let path = "Media/\(file.sha256)\(try fileExtension(source))"
            media[path] = .init(path: path, size: file.size, sha256: file.sha256)
            files[path] = source
            placements.append(.init(path: file.path, media: path))
        }
        let snapshot = FileSnapshot(id: manifest.id, createdAt: manifest.createdAt, appVersion: manifest.appVersion, deviceId: manifest.deviceId,
                                    deviceName: manifest.deviceName, actorId: manifest.actorId, accountId: manifest.accountId,
                                    migrations: manifest.migrations, revision: manifest.revision, ledgerCount: manifest.ledgerCount,
                                    expenseCount: manifest.expenseCount, missingCloudImages: manifest.missingCloudImages,
                                    omittedFiles: manifest.omittedFiles, segments: segments.sorted { $0.path < $1.path },
                                    media: media.values.sorted { $0.path < $1.path }, placements: placements.sorted { $0.path < $1.path })
        return EncodedSnapshot(snapshot: snapshot, files: files)
    }

    // Published files are immutable: an existing file must already hold the same bytes. Paths in `known` were verified
    // when this installation published them, so only their presence and size are checked instead of reading (and
    // downloading) them again.
    @discardableResult
    public static func write(_ encoded: EncodedSnapshot, to root: URL, known: Set<String> = []) throws -> [String] {
        var written: [String] = []
        let entries = encoded.snapshot.segments.map { ($0.path, $0.size, $0.sha256) } + encoded.snapshot.media.map { ($0.path, $0.size, $0.sha256) }
        for (path, size, sha256) in entries {
            let url = root.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: url.path) {
                if known.contains(path) {
                    guard try BackupArchive.size(url) == size else { throw BackupError.invalid(.fileDigest) }
                } else {
                    try verify(url, size: size, sha256: sha256)
                }
                continue
            }
            if FileManager.default.fileExists(atPath: placeholder(url).path) { continue }
            guard let source = encoded.files[path] else { throw BackupError.invalid(.manifestFile) }
            try place(source, at: url, size: size, sha256: sha256)
            written.append(path)
        }
        return written
    }

    // Copied under a temporary name and moved into place once verified, so an interrupted copy never sits at the
    // content-addressed path where it would look like a published file with the wrong bytes.
    private static func place(_ source: URL, at url: URL, size: Int64, sha256: String) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partial = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).partial")
        defer { try? manager.removeItem(at: partial) }
        try manager.copyItem(at: source, to: partial)
        try verify(partial, size: size, sha256: sha256)
        try manager.moveItem(at: partial, to: url)
    }

    public static func placeholder(_ url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
    }

    static func verify(_ url: URL, size: Int64, sha256: String) throws {
        try BackupArchive.regularFile(url, maximum: size)
        guard try BackupArchive.size(url) == size, try BackupArchive.digest(url) == sha256 else { throw BackupError.invalid(.fileDigest) }
    }

    static func fileExtension(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let head = [UInt8](try file.read(upToCount: 12) ?? Data())
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return ".jpg" }
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return ".png" }
        if head.starts(with: [0x47, 0x49, 0x46]) { return ".gif" }
        if head.count == 12, head[0...3] == [0x52, 0x49, 0x46, 0x46], head[8...11] == [0x57, 0x45, 0x42, 0x50] { return ".webp" }
        if head.count == 12, head[4...7] == [0x66, 0x74, 0x79, 0x70] {
            let brand = String(decoding: head[8...11], as: UTF8.self)
            if ["heic", "heix", "mif1", "msf1"].contains(brand) { return ".heic" }
        }
        return ""
    }
}

extension Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
