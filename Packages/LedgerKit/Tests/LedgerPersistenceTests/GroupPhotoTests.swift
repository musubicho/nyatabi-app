import Foundation
import LedgerDomain
@testable import LedgerPersistence
import Testing

private let groupPhotoBytes = Data("saved group photo".utf8)
private let groupThumbBytes = Data("thumbnail".utf8)
private let photoLedger = EntityID(rawValue: 71)
private var groupPhoto: GroupImage {
    GroupImage(sha256: BlobStore.hash(groupPhotoBytes), thumb: BlobStore.hash(groupThumbBytes), thumbhash: "hash", width: 4, height: 3)
}

private func savePhoto(_ store: LedgerStore, owner: String) throws {
    try store.rememberGroupPhoto(owner: owner, ledgerId: photoLedger, image: groupPhoto, at: .distantPast)
    #expect(try store.saveGroupPhotoFile(owner: owner, ledgerId: photoLedger, sha256: groupPhoto.sha256, data: groupPhotoBytes))
    #expect(try store.saveGroupPhotoFile(owner: owner, ledgerId: photoLedger, sha256: groupPhoto.thumb, data: groupThumbBytes))
}

@Test func groupPhotosSurviveReopeningAndCacheCleanup() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("ledger.sqlite"), actorId = EntityID()
    let first = try LedgerStore.onDisk(at: url, actorId: actorId)
    try savePhoto(first, owner: "alice")
    try first.clearContextCache()
    try first.close()
    let reopened = try LedgerStore.onDisk(at: url, actorId: actorId)
    #expect(try reopened.groupPhotoFile(owner: "alice", ledgerId: photoLedger, sha256: groupPhoto.sha256) == groupPhotoBytes)
    #expect(try reopened.groupPhotoFile(owner: "bob", ledgerId: photoLedger, sha256: groupPhoto.sha256) == nil)
    try reopened.close()
}

@Test func deletingOneAccountsPhotoPreservesOtherCopiesAndDoesNotRedownload() throws {
    let store = try LedgerStore.inMemory()
    try savePhoto(store, owner: "alice")
    try savePhoto(store, owner: "bob")
    try store.deleteGroupPhotos(owner: "alice", items: [(photoLedger, groupPhoto.sha256)])
    try store.rememberGroupPhoto(owner: "alice", ledgerId: photoLedger, image: groupPhoto, at: Date())
    #expect(try !store.saveGroupPhotoFile(owner: "alice", ledgerId: photoLedger, sha256: groupPhoto.sha256, data: groupPhotoBytes))
    #expect(try store.storedGroupPhotos(owner: "alice").isEmpty)
    #expect(try store.groupPhotoFile(owner: "bob", ledgerId: photoLedger, sha256: groupPhoto.sha256) == groupPhotoBytes)
    try store.deleteGroupPhotos(owner: "bob", items: [(photoLedger, groupPhoto.sha256)])
    #expect(!store.blobs.exists(groupPhoto.sha256))
}

@Test func groupPhotoBackupRestoresActualFilesWithoutGroupMessageCache() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try LedgerStore.onDisk(at: root.appendingPathComponent("source/ledger.sqlite"), actorId: EntityID())
    try savePhoto(store, owner: "alice")
    try savePhoto(store, owner: "bob")
    let package = root.appendingPathComponent("photos.nyatabi-backup")
    let manifest = try store.makeBackup(at: package, deviceId: UUID(), deviceName: "Phone", appVersion: "1", accountId: "alice")
    #expect(manifest.files.contains { $0.path == "Blobs/\(groupPhoto.sha256)" })
    _ = try BackupArchive.prepareRestore(from: package, to: root.appendingPathComponent("restored"), accountId: "alice", actorId: EntityID())
    let restored = try LedgerStore.onDisk(at: root.appendingPathComponent("restored/ledger.sqlite"), actorId: EntityID())
    #expect(try restored.groupPhotoFile(owner: "alice", ledgerId: photoLedger, sha256: groupPhoto.sha256) == groupPhotoBytes)
    #expect(try restored.storedGroupPhotos(owner: "bob").isEmpty)
    #expect(try store.groupPhotoFile(owner: "bob", ledgerId: photoLedger, sha256: groupPhoto.sha256) == groupPhotoBytes)
    try restored.close()
    try store.close()
}

@Test func signingInAdoptsOnlyTheUnboundDevicesPhotos() throws {
    let store = try LedgerStore.inMemory()
    try savePhoto(store, owner: "device:\(store.actorId)")
    try savePhoto(store, owner: "bob")
    try store.adoptUnboundGroupPhotos(accountId: "alice")
    #expect(try store.groupPhotoFile(owner: "alice", ledgerId: photoLedger, sha256: groupPhoto.sha256) == groupPhotoBytes)
    #expect(try store.storedGroupPhotos(owner: "device:\(store.actorId)").isEmpty)
    #expect(try store.groupPhotoFile(owner: "bob", ledgerId: photoLedger, sha256: groupPhoto.sha256) == groupPhotoBytes)
}

@Test func corruptedGroupPhotoCannotBeSavedUnderAnotherHash() throws {
    let store = try LedgerStore.inMemory()
    try store.rememberGroupPhoto(owner: "alice", ledgerId: photoLedger, image: groupPhoto, at: Date())
    #expect(throws: (any Error).self) {
        try store.saveGroupPhotoFile(owner: "alice", ledgerId: photoLedger, sha256: groupPhoto.sha256, data: groupThumbBytes)
    }
    #expect(try store.storedGroupPhotos(owner: "alice").isEmpty)
}
