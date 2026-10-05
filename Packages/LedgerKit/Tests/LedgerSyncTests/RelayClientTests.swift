import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

func makeClient(_ relay: FakeRelay, actorId: EntityID = EntityID()) -> RelayClient {
    RelayClient(baseURL: relay.baseURL, actorId: actorId, defaults: UserDefaults(suiteName: EntityID().description)!, session: relay.session)
}

@Test func registersOnFirstUseAndSharesALedger() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let ledger = EntityID()
    let generation = try await client.ensureLedger(ledger)
    #expect(!generation.isEmpty)
    #expect(try await client.ensureLedger(ledger) == generation)
    #expect(relay.withState { $0.requests.filter { $0 == "POST /api/devices" }.count } == 1)
}

@Test func pushesRawPayloadsAndPullsThemBackAsActions() async throws {
    let relay = FakeRelay()
    let actor = EntityID()
    let client = makeClient(relay, actorId: actor)
    let ledger = EntityID()
    _ = try await client.ensureLedger(ledger)
    let payload = #"{"participant":[{"id":"X","latitude":26.123456789,"version":"3"}]}"#
    let action = SyncAction(id: HLC(physicalMs: 1_700_000_000_000, counter: 0, deviceId: actor).id, ledgerId: ledger, entity: .participant,
                            entityId: EntityID(), payload: payload, actorId: actor, serverSeq: nil)
    #expect(try await client.push(ledgerId: ledger, actions: [action]).map(\.seq) == [1])

    let page = try await client.pull(ledgerId: ledger, after: 0, limit: 500)
    #expect(page.lastSeq == 1 && page.hasMore == false)
    let pulled = try #require(page.actions.first)
    #expect(pulled.id == action.id && pulled.entityId == action.entityId && pulled.actorId == actor && pulled.serverSeq == 1)
    #expect(try JSONSerialization.jsonObject(with: Data(pulled.payload.utf8)) as? NSDictionary == JSONSerialization.jsonObject(with: Data(payload.utf8)) as? NSDictionary)
}

@Test func reRegistersOnceWhenTheTokenIsNoLongerKnown() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    _ = try await client.ensureLedger(EntityID())
    relay.revokeAllTokens()
    let other = EntityID()
    #expect(try await !client.ensureLedger(other).isEmpty)
}

@Test func mapsServerErrors() async throws {
    let relay = FakeRelay()
    let owner = makeClient(relay)
    let stranger = makeClient(relay)
    let ledger = EntityID()
    _ = try await owner.ensureLedger(ledger)
    await #expect(throws: RelayError.forbidden) { try await stranger.pull(ledgerId: ledger, after: 0, limit: 10) }
    await #expect(throws: RelayError.gone) { try await stranger.redeem(token: "nope") }
    relay.withState { $0.offline = true }
    await #expect(throws: RelayError.offline) { try await owner.pull(ledgerId: ledger, after: 0, limit: 10) }
}

@Test func invitesRedeemAndMembers() async throws {
    let relay = FakeRelay()
    let owner = makeClient(relay)
    let friendId = EntityID()
    let friend = makeClient(relay, actorId: friendId)
    let ledger = EntityID()
    _ = try await owner.ensureLedger(ledger)
    let invite = try await owner.createInvite(ledgerId: ledger, kind: .link)
    #expect(try await friend.redeem(token: invite.token) == ledger)
    #expect(try await owner.members(ledgerId: ledger).map(\.deviceId).contains(friendId))
    try await owner.removeMember(ledgerId: ledger, deviceId: friendId)
    await #expect(throws: RelayError.membershipRemoved) { try await friend.pull(ledgerId: ledger, after: 0, limit: 10) }
}

@Test func downloadsAndDeletesCloudPhotos() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let session = try await client.signIn(appleIdToken: "alice", nonce: "n")
    let id = EntityID()
    relay.withState { $0.cloudImages[id.description] = Data([1, 2, 3]) }
    #expect(try await client.image(sessionToken: session, id: id) == Data([1, 2, 3]))
    #expect(try await client.deleteImages(sessionToken: session, ids: [id, EntityID()]) == [id])
    await #expect(throws: RelayError.rejected(404, "NOT_FOUND")) { try await client.image(sessionToken: session, id: id) }
}

@Test func aDownloadedCloudPhotoIsKeptOnThePhone() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let session = try await client.signIn(appleIdToken: "alice", nonce: "n")
    let store = try LedgerStore.inMemory()
    let conversation = try store.openCloudConversation(scope: .home)
    let messageId = EntityID(), imageId = EntityID()
    let json = """
        {"id":"\(messageId)","role":"user","text":"","status":"complete","kind":"text","createdAt":1790000000000,"updatedAt":1790000000000,
         "images":[{"id":"\(imageId)","mimeType":"image/jpeg","byteCount":3,"sha256":"039058c6f2c0cb492c533b0a4d14ef77cc0f78abccced5287d84a1a2011cfb81"}]}
        """
    try store.mirrorCloudMessages(conversationId: conversation.id, [JSONDecoder().decode(CloudMessage.self, from: Data(json.utf8))], activeRunId: nil)
    relay.withState { $0.cloudImages[imageId.description] = Data([1, 2, 3]) }
    #expect(try await client.downloadImage(imageId, into: store, sessionToken: session) == Data([1, 2, 3]))
    #expect(try store.messagePhotos(messageId: messageId).map(\.data) == [Data([1, 2, 3])])
}
