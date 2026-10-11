import CryptoKit
import Foundation
@testable import LedgerPersistence
import Testing

private func blobFixture() -> (BlobStore, URL) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    return (BlobStore(directory: directory), directory)
}

@Test func storingTheSameBytesTwiceKeepsOneFileNamedByItsHash() throws {
    let (blobs, directory) = blobFixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let bytes = Data("receipt".utf8)
    let first = try blobs.put(bytes)
    let second = try blobs.put(bytes)
    #expect(first == second)
    #expect(first == SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == [first])
    #expect(try blobs.data(first) == bytes)
}

@Test func removingABlobDeletesItsFile() throws {
    let (blobs, directory) = blobFixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let hash = try blobs.put(Data([1, 2, 3]))
    #expect(blobs.exists(hash))
    blobs.remove(hash)
    #expect(!blobs.exists(hash))
    #expect(throws: (any Error).self) { try blobs.data(hash) }
}
