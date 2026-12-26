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
    await #expect(throws: RelayError.forbidden("NOT_MEMBER")) { try await stranger.pull(ledgerId: ledger, after: 0, limit: 10) }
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
