import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

private func tripPair() async throws -> (FakeRelay, SyncDevice, SyncDevice, EntityID) {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay, group: true)
    let friend = try await SyncDevice(relay, group: true)
    let (ledger, _) = try phone.store.createLedger(name: "Kyoto", currency: "JPY", myName: "innei")
    try await phone.engine.share(ledgerId: ledger.id)
    try await friend.engine.join(token: try await phone.client.createInvite(ledgerId: ledger.id, kind: .link).token)
    #expect(await phone.reconnect())
    #expect(await friend.reconnect())
    return (relay, phone, friend, ledger.id)
}

private func group(_ device: SyncDevice) async -> GroupSync { await device.engine.group! }

@Test func helloReportsTheGroupCursorOfSharedLedgersOnly() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay, group: true)
    let (shared, _) = try phone.store.createLedger(name: "Kyoto", currency: "JPY", myName: "innei")
    let (solo, _) = try phone.store.createLedger(name: "Home", currency: "JPY", myName: "innei")
    try await phone.engine.share(ledgerId: shared.id)
    _ = try await phone.signIn("alice")
    _ = try await phone.client.setCloudSync(true)
    try await phone.engine.share(ledgerId: solo.id, shared: false)
    _ = try (await group(phone)).store.apply(ledgerId: shared.id, prevSeq: 0, messages: [])
    relay.withState { $0.helloFrames.removeAll() }
    await phone.engine.refresh()

    _ = await eventually { relay.withState { !$0.helloFrames.isEmpty } }
    let items = relay.withState { $0.helloFrames.last?["ledgers"] as? [[String: Any]] ?? [] }
    let byId = Dictionary(uniqueKeysWithValues: items.map { ($0["id"] as! String, $0) })
    #expect(byId[shared.id.description]?["groupCursor"] as? Int == 0)
    #expect(byId[solo.id.description]?["groupCursor"] == nil)
}

@Test func aMessageSentOnOneDeviceReachesTheOtherAndClearsTheDraft() async throws {
    let (_, phone, friend, ledgerId) = try await tripPair()
    let phoneGroup = await group(phone)
    let friendGroup = await group(friend)
    let received = LockedBox<[GroupMessage]>([])
    await friendGroup.onLiveMessage { message in received.mutate { $0.append(message) } }

    try await phoneGroup.send(ledgerId: ledgerId, body: "Dinner at 7?", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "innei")

    #expect(await eventually { (try? friendGroup.store.messages(ledgerId: ledgerId, before: nil, limit: 10).map(\.body)) == ["Dinner at 7?"] })
    #expect(await eventually { (try? phoneGroup.store.drafts().isEmpty) == true })
    #expect(try phoneGroup.store.messages(ledgerId: ledgerId, before: nil, limit: 10).count == 1)
    #expect(received.value.map(\.body) == ["Dinner at 7?"])
}

@Test func aRefusedGroupSendFailsTheDraftWithoutTouchingTheActionOutbox() async throws {
    let (relay, phone, _, ledgerId) = try await tripPair()
    relay.withState { $0.refuseGroupSends = "NOT_MEMBER" }
    let phoneGroup = await group(phone)
    try await phoneGroup.send(ledgerId: ledgerId, body: "hi", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "innei")
    #expect(await eventually { (try? phoneGroup.store.drafts().first?.error) == "NOT_MEMBER" })
    #expect(await phone.engine.status == .idle)
}

@Test func removalFromTheTripDropsUnsentDrafts() async throws {
    let (relay, phone, _, ledgerId) = try await tripPair()
    let phoneGroup = await group(phone)
    relay.withState { $0.offline = true }
    relay.dropSockets()
    _ = await eventually { await phone.engine.connection != .online }
    try await phoneGroup.send(ledgerId: ledgerId, body: "late", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "innei")
    relay.remove(device: phone.store.actorId, from: ledgerId)
    relay.withState { $0.offline = false }
    #expect(await phone.reconnect())
    #expect(await eventually { (try? phoneGroup.store.drafts().isEmpty) == true })
    #expect(relay.withState { $0.groupFrames.allSatisfy { $0["type"] as? String != "group.send" } })
}

@Test func aFullCloudReachesTheDraftAsStorageFullRatherThanTooLarge() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay, group: true)
    relay.withState { $0.refuseGroupImages = (413, "STORAGE_FULL") }
    await #expect(throws: RelayError.rejected(413, "STORAGE_FULL")) {
        try await phone.client.putGroupImage(ledgerId: EntityID(), sha256: String(repeating: "a", count: 64), data: Data([1]))
    }
}

@Test func uploadsEachMissingOriginalBeforeItsThumbnail() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay, group: true)
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for name in ["a.jpg", "ta.jpg", "b.jpg", "tb.jpg"] { try Data(name.utf8).write(to: directory.appending(path: name)) }
    relay.withState { $0.groupImageUploads = ["b"] }
    let images = ["a", "b"].map { GroupDraftImage(sha256: $0, thumb: "t\($0)", thumbhash: "h", width: 1, height: 1, file: "\($0).jpg", thumbFile: "t\($0).jpg") }
    try await phone.client.uploadGroupImages(ledgerId: EntityID(), images: images, directory: directory)
    #expect(relay.withState { $0.groupImageUploads } == ["b", "a", "ta?thumbnailOf=a", "tb?thumbnailOf=b"])
}

final class LockedBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}

@Test func aGroupFrameTellsADeviceThatMissedTheShareThatItsLedgerIsShared() async throws {
    let (_, phone, friend, ledgerId) = try await tripPair()
    let generation = try #require(try friend.store.syncLedgers().first { $0.ledgerId == ledgerId }?.generation)
    try friend.store.prepareSync(ledgerId: ledgerId, generation: generation, shared: false)

    try await (await group(phone)).send(ledgerId: ledgerId, body: "hi", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "innei")

    #expect(await eventually { (try? friend.store.syncLedgers().first { $0.ledgerId == ledgerId }?.shared) == true })
}

@Test func startsWithTheStoredAccountSoOwnMessagesFromOtherDevicesAreNotUnread() async throws {
    let relay = FakeRelay()
    let device = try await SyncDevice(relay)
    let sync = GroupSync(store: try GroupStore.inMemory(), client: device.client, draftDirectory: FileManager.default.temporaryDirectory, userId: "alice")
    #expect(await sync.me.userId == "alice")
}
