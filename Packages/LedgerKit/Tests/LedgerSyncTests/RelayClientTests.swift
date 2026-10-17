import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing
import Synchronization

func makeClient(_ relay: FakeRelay, actorId: EntityID = EntityID()) -> RelayClient {
    RelayClient(baseURL: relay.baseURL, actorId: actorId, defaults: UserDefaults(suiteName: EntityID().description)!, session: relay.session)
}

@Test func registersOnFirstUseAndSharesALedger() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let ledger = EntityID()
    let generation = try await client.ensureLedger(ledger, shared: true).generation
    #expect(!generation.isEmpty)
    #expect(try await client.ensureLedger(ledger, shared: true).generation == generation)
    #expect(relay.withState { $0.requests.filter { $0 == "POST /api/devices" }.count } == 1)
}

@Test func pushesRawPayloadsAndPullsThemBackAsActions() async throws {
    let relay = FakeRelay()
    let actor = EntityID()
    let client = makeClient(relay, actorId: actor)
    let ledger = EntityID()
    _ = try await client.ensureLedger(ledger, shared: true)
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
    _ = try await client.ensureLedger(EntityID(), shared: true)
    relay.revokeAllTokens()
    let other = EntityID()
    #expect(try await !client.ensureLedger(other, shared: true).generation.isEmpty)
}

@Test func mapsServerErrors() async throws {
    let relay = FakeRelay()
    let owner = makeClient(relay)
    let stranger = makeClient(relay)
    let ledger = EntityID()
    _ = try await owner.ensureLedger(ledger, shared: true)
    await #expect(throws: RelayError.forbidden) { try await stranger.pull(ledgerId: ledger, after: 0, limit: 10) }
    await #expect(throws: RelayError.gone) { try await stranger.redeem(token: "nope") }
    relay.withState { $0.offline = true }
    await #expect(throws: RelayError.offline) { try await owner.pull(ledgerId: ledger, after: 0, limit: 10) }
}

@Test func sendsAppVersionWithHTTPAndSocketRequests() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    try await client.checkCompatibility()
    let request = try await client.socketRequest()
    #expect(request.value(forHTTPHeaderField: RelayClient.appVersionHeader) == RelayClient.appVersion)
    #expect(relay.withState { $0.appVersions.allSatisfy { $0 == RelayClient.appVersion } })
}

@Test func upgradeRefusalKeepsTheDeviceTokenAndCanBeLifted() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let token = try await client.token()
    let notices = Mutex(0)
    client.onCompatibilityChanged { notices.withLock { $0 += 1 } }
    relay.withState { $0.upgradeRequired = true }
    await #expect(throws: RelayError.upgradeRequired) { try await client.checkCompatibility() }
    await #expect(throws: RelayError.upgradeRequired) { try await client.members(ledgerId: EntityID()) }
    #expect(notices.withLock { $0 } == 1)
    #expect(try await client.token() == token)
    #expect(relay.withState { $0.requests.filter { $0 == "POST /api/devices" }.count } == 1)
    relay.withState { $0.upgradeRequired = false }
    try await client.checkCompatibility()
}

@Test func invitesRedeemAndMembers() async throws {
    let relay = FakeRelay()
    let owner = makeClient(relay)
    let friendId = EntityID()
    let friend = makeClient(relay, actorId: friendId)
    let ledger = EntityID()
    _ = try await owner.ensureLedger(ledger, shared: true)
    let invite = try await owner.createInvite(ledgerId: ledger, kind: .link)
    #expect(try await friend.redeem(token: invite.token) == ledger)
    #expect(try await owner.members(ledgerId: ledger).map(\.deviceId).contains(friendId))
    try await owner.removeMember(ledgerId: ledger, deviceId: friendId)
    await #expect(throws: RelayError.membershipRemoved) { try await friend.pull(ledgerId: ledger, after: 0, limit: 10) }
}
