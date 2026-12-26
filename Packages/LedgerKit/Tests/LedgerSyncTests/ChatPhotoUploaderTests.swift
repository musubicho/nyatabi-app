import Foundation
import LedgerDomain
@testable import LedgerPersistence
@testable import LedgerSync
import Synchronization
import Testing

private let receipt = AgentImage(mimeType: "image/jpeg", data: Data([0xFF, 0xD8, 0xFF, 0x01]))
private let ramen = AgentImage(mimeType: "image/jpeg", data: Data([0xFF, 0xD8, 0xFF, 0x02]))

private func bound(_ relay: FakeRelay, _ store: LedgerStore) -> RelayClient {
    relay.bind(store.actorId, to: "alice")
    return makeClient(relay, actorId: store.actorId)
}

private func photoMessage(_ store: LedgerStore, _ images: [AgentImage]) throws -> EntityID {
    let chat = try store.openConversation(scope: .home)
    return try store.beginPhotoMessage(conversationId: chat.id, text: "小票", images: images)
}

@Test func photosReachTheRelayAndReportProgressUpToDone() async throws {
    let relay = FakeRelay()
    let store = try LedgerStore.inMemory()
    let message = try photoMessage(store, [receipt, ramen])
    let seen = Mutex<[EntityID: Double]>([:])
    let uploaded = await ChatPhotoUploader(store: store, client: bound(relay, store)).upload(messageId: message) { id, fraction in
        seen.withLock { $0[id] = fraction }
    }
    #expect(uploaded)
    #expect(try store.messagePhotos(messageId: message).map(\.upload) == [.uploaded, .uploaded])
    #expect(seen.withLock { Array($0.values) } == [1, 1])
    #expect(relay.withState { $0.chatBlobs.values.map(\.data).sorted { $0.last! < $1.last! } } == [receipt.data, ramen.data])
}

@Test func aPhotoTheRelayAlreadyHasIsNotSentAgain() async throws {
    let relay = FakeRelay()
    let store = try LedgerStore.inMemory()
    let client = bound(relay, store)
    _ = await ChatPhotoUploader(store: store, client: client).upload(messageId: try photoMessage(store, [receipt])) { _, _ in }
    let chat = try store.openConversation(scope: .home)
    let again = try store.beginPhotoMessage(conversationId: chat.id, text: "", images: [receipt])
    #expect(await ChatPhotoUploader(store: store, client: client).upload(messageId: again) { _, _ in })
    #expect(relay.withState { $0.requests.filter { $0.hasPrefix("PUT /api/chat/blobs/") }.count } == 1)
    #expect(try store.messagePhotos(messageId: again).map(\.upload) == [.uploaded])
}

@Test func aRejectedPhotoFailsWithItsReasonAndTheOtherStillGoesUp() async throws {
    let relay = FakeRelay()
    let store = try LedgerStore.inMemory()
    let message = try photoMessage(store, [receipt, ramen])
    relay.withState { $0.failingBlobs = [MessageImageFile.sha256(ramen.data)] }
    #expect(!(await ChatPhotoUploader(store: store, client: bound(relay, store)).upload(messageId: message) { _, _ in }))
    #expect(try store.messagePhotos(messageId: message).map(\.upload) == [.uploaded, .failed("server:INTERNAL_ERROR")])
}

@Test func photosFailAsOfflineWhenTheRelayCannotBeReached() async throws {
    let relay = FakeRelay()
    let store = try LedgerStore.inMemory()
    let client = bound(relay, store)
    let message = try photoMessage(store, [receipt])
    relay.withState { $0.offline = true }
    #expect(!(await ChatPhotoUploader(store: store, client: client).upload(messageId: message) { _, _ in }))
    #expect(try store.messagePhotos(messageId: message).map(\.upload) == [.failed("offline")])
}
