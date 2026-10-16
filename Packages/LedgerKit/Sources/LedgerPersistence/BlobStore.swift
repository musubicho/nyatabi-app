import CryptoKit
import Foundation
import GRDB

struct BlobStore: Sendable {
    let directory: URL

    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    static func isHash(_ name: String) -> Bool {
        name.utf8.count == 64 && name.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func url(_ hash: String) -> URL { directory.appendingPathComponent(hash) }

    func exists(_ hash: String) -> Bool { FileManager.default.fileExists(atPath: url(hash).path) }

    func data(_ hash: String) throws -> Data { try Data(contentsOf: url(hash)) }

    @discardableResult
    func put(_ data: Data) throws -> String {
        let hash = Self.hash(data)
        guard !exists(hash) else { return hash }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url(hash), options: .atomic)
        return hash
    }

    func remove(_ hash: String) { try? FileManager.default.removeItem(at: url(hash)) }

    func hashes() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter(Self.isHash)
    }
}

extension LedgerStore {
    var blobs: BlobStore { BlobStore(directory: blobDirectory) }

    // Blobs are written inside the write transaction that references them, so deciding a file is unused
    // and deleting it must also hold the write lock; otherwise another process can adopt the file in between.
    func removeUnreferencedBlobs(_ hashes: some Sequence<String>) throws {
        let blobs = blobs
        try writer.write { db in
            for hash in Set(hashes) where try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM receiptPage WHERE imageHash = ?1 OR originalHash = ?1 OR thumbnailHash = ?1 UNION ALL SELECT 1 FROM groupPhoto WHERE removedAt IS NULL AND (sha256 = ?1 OR thumbnailSha256 = ?1))", arguments: [hash]) != true {
                blobs.remove(hash)
            }
        }
    }

    func sweepBlobs() throws {
        let blobs = blobs
        try writer.write { db in
            let referenced = Set(try String.fetchAll(db, sql: "SELECT imageHash FROM receiptPage UNION SELECT originalHash FROM receiptPage WHERE originalHash IS NOT NULL UNION SELECT thumbnailHash FROM receiptPage WHERE thumbnailHash IS NOT NULL UNION SELECT sha256 FROM groupPhoto WHERE removedAt IS NULL UNION SELECT thumbnailSha256 FROM groupPhoto WHERE removedAt IS NULL"))
            for hash in blobs.hashes() where !referenced.contains(hash) { blobs.remove(hash) }
        }
    }
}
