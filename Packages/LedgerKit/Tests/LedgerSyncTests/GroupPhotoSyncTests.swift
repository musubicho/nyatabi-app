import CryptoKit
import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

@Test func receivingGroupPhotosSavesOriginalsIndependentlyOfTheMessageCache() async throws {
    let relay = FakeRelay(), ledgerId = EntityID()
    let store = try LedgerStore.inMemory()
    let client = makeClient(relay, actorId: store.actorId)
    let cache = try GroupStore.inMemory()
    let group = GroupSync(store: cache, client: client, draftDirectory: FileManager.default.temporaryDirectory, userId: "alice", photoStore: store)
    let data = Data("group original".utf8), thumbnail = Data("group thumbnail".utf8)
    func hash(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
    let image = GroupImage(sha256: hash(data), thumb: hash(thumbnail), thumbhash: "h", width: 4, height: 3)
    relay.withState {
        $0.groupPhotoBytes["\(ledgerId)/\(image.sha256)"] = data
        $0.groupPhotoBytes["\(ledgerId)/\(image.thumb)"] = thumbnail
    }
    let message = GroupMessage(id: EntityID(), ledgerId: ledgerId, ordinal: 1, seq: 1, senderUserId: "bob", senderDeviceId: EntityID(),
                               senderParticipantId: "p", senderName: "Bob", kind: .image, body: "", mentions: [], replyTo: nil,
                               images: [image], reactions: [:], createdAt: Date(), editedAt: nil, deletedAt: nil)
    try await group.receive(.group(ledgerId: ledgerId, prevSeq: 0, messages: [message], hasMore: false))
    #expect(await eventually { (try? store.groupPhotoFile(owner: "alice", ledgerId: ledgerId, sha256: image.sha256)) == data })
    relay.withState { $0.groupPhotoBytes.removeAll() }
    try cache.wipe()
    #expect(try store.groupPhotoFile(owner: "alice", ledgerId: ledgerId, sha256: image.sha256) == data)
    try store.deleteGroupPhotos(owner: "alice", items: [(ledgerId, image.sha256)])
    try await group.receive(.groupReset(ledgerId: ledgerId, lastSeq: 1, messages: [message], more: false))
    #expect(try store.groupPhotoFile(owner: "alice", ledgerId: ledgerId, sha256: image.sha256) == nil)
    #expect(try !store.canReceiveGroupPhoto(owner: "alice", ledgerId: ledgerId, sha256: image.sha256))
}

@Test func photosDiscoveredAfterConnectingAreDownloadedWithoutAnotherMessage() async throws {
    let relay = FakeRelay(), ledgerId = EntityID()
    let store = try LedgerStore.inMemory()
    let cache = try GroupStore.inMemory()
    let group = GroupSync(store: cache, client: makeClient(relay, actorId: store.actorId),
                          draftDirectory: FileManager.default.temporaryDirectory, userId: "alice", photoStore: store)
    await group.connected()
    #expect(await eventually { await group.photoDownloads == nil })

    let original = Data("legacy original".utf8), thumbnail = Data("legacy thumbnail".utf8)
    func hash(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
    let image = GroupImage(sha256: hash(original), thumb: hash(thumbnail), thumbhash: "h", width: 4, height: 3)
    relay.withState {
        $0.groupPhotoBytes["\(ledgerId)/\(image.sha256)"] = original
        $0.groupPhotoBytes["\(ledgerId)/\(image.thumb)"] = thumbnail
    }
    try store.rememberGroupPhoto(owner: "alice", ledgerId: ledgerId, image: image, at: .distantPast)
    await group.downloadPendingPhotos()
    #expect(await eventually { (try? store.groupPhotoFile(owner: "alice", ledgerId: ledgerId, sha256: image.sha256)) == original })
    #expect(try store.groupPhotoFile(owner: "alice", ledgerId: ledgerId, sha256: image.thumb) == thumbnail)
    await group.disconnected()
}

@Test func expiredRelayPhotosAreNotRequestedAgainUntilTheyArriveInANewMessage() async throws {
    let relay = FakeRelay(), ledgerId = EntityID()
    let store = try LedgerStore.inMemory()
    let cache = try GroupStore.inMemory()
    let group = GroupSync(store: cache, client: makeClient(relay, actorId: store.actorId),
                          draftDirectory: FileManager.default.temporaryDirectory, userId: "alice", photoStore: store)
    let original = Data("expired original".utf8), thumbnail = Data("expired thumbnail".utf8)
    func hash(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
    let image = GroupImage(sha256: hash(original), thumb: hash(thumbnail), thumbhash: "h", width: 4, height: 3)
    let message = GroupMessage(id: EntityID(), ledgerId: ledgerId, ordinal: 1, seq: 1, senderUserId: "bob", senderDeviceId: EntityID(),
                               senderParticipantId: "p", senderName: "Bob", kind: .image, body: "", mentions: [], replyTo: nil,
                               images: [image], reactions: [:], createdAt: Date(), editedAt: nil, deletedAt: nil)
    func photoRequests() -> Int { relay.withState { $0.requests.filter { $0.hasPrefix("GET /api/group/images/") }.count } }

    try await group.receive(.groupReset(ledgerId: ledgerId, lastSeq: 1, messages: [message], more: false))
    #expect(await eventually { await group.photoDownloads == nil && photoRequests() == 2 })
    #expect(try store.isGroupPhotoUnavailable(owner: "alice", ledgerId: ledgerId, sha256: image.sha256))

    await group.connected()
    #expect(await eventually { await group.photoDownloads == nil })
    #expect(photoRequests() == 2)

    relay.withState {
        $0.groupPhotoBytes["\(ledgerId)/\(image.sha256)"] = original
        $0.groupPhotoBytes["\(ledgerId)/\(image.thumb)"] = thumbnail
    }
    try await group.receive(.group(ledgerId: ledgerId, prevSeq: 1, messages: [message], hasMore: false))
    #expect(await eventually { (try? store.groupPhotoFile(owner: "alice", ledgerId: ledgerId, sha256: image.sha256)) == original })
    #expect(try !store.isGroupPhotoUnavailable(owner: "alice", ledgerId: ledgerId, sha256: image.sha256))
    await group.disconnected()
}
