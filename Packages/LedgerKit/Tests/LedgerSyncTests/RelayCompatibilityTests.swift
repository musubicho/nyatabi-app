import Foundation
import LedgerDomain
@testable import LedgerSync
import Testing

@Test func compatibilityChecksNumericVersionBoundaries() {
    let defaults = UserDefaults(suiteName: EntityID().description)!
    let url = URL(string: "https://relay.test")!
    for (installed, minimum, blocked) in [("1.2", "1.2.0", false), ("1.2.9", "1.2.10", true), ("1.10.0", "1.2.10", false), ("1", "2", true)] {
        let policy = RelayCompatibility(baseURL: url, appVersion: installed, defaults: defaults)
        policy.record(minimumVersion: minimum)
        #expect(policy.requiresUpgrade == blocked)
    }
}

@Test func upgradeNoticeSurvivesRelaunchAndChangesWithTheRequirement() {
    let defaults = UserDefaults(suiteName: EntityID().description)!
    let url = URL(string: "https://relay.test")!
    let policy = RelayCompatibility(baseURL: url, appVersion: "1.0", defaults: defaults)
    policy.record(minimumVersion: "2.0", refused: true)
    #expect(policy.shouldShowUpgradeNotice)
    policy.acknowledgeUpgradeNotice()
    let relaunched = RelayCompatibility(baseURL: url, appVersion: "1.0", defaults: defaults)
    #expect(relaunched.requiresUpgrade)
    #expect(!relaunched.shouldShowUpgradeNotice)
    relaunched.record(minimumVersion: "2.0.0", refused: true)
    #expect(!relaunched.shouldShowUpgradeNotice)
    relaunched.record(minimumVersion: "2.1", refused: true)
    #expect(relaunched.shouldShowUpgradeNotice)
    let updated = RelayCompatibility(baseURL: url, appVersion: "2.1", defaults: defaults)
    #expect(!updated.requiresUpgrade)
    let otherServer = RelayCompatibility(baseURL: URL(string: "https://other.test")!, appVersion: "1.0", defaults: defaults)
    #expect(!otherServer.requiresUpgrade)
}

@Test func compatibilityRefusalStopsBusinessRequestsBeforeDeviceRegistration() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    relay.withState { $0.upgradeRequired = true }
    await #expect(throws: RelayError.upgradeRequired) { try await client.members(ledgerId: EntityID()) }
    let count = relay.withState { $0.requests.count }
    await #expect(throws: RelayError.upgradeRequired) { try await client.socketRequest() }
    await #expect(throws: RelayError.upgradeRequired) { try await client.signIn(appleIdToken: "unused", nonce: "unused") }
    #expect(relay.withState { $0.requests == ["GET /api/client"] && $0.devices.isEmpty })
    #expect(count == 1)
    relay.withState { $0.offline = true }
    await #expect(throws: RelayError.offline) { try await client.checkCompatibility() }
    #expect(client.compatibility.requiresUpgrade)
    relay.withState { $0.offline = false; $0.upgradeRequired = false }
    try await client.checkCompatibility()
    #expect(!client.compatibility.requiresUpgrade)
    #expect(try await client.socketRequest().value(forHTTPHeaderField: "Authorization") != nil)
}

@Test func cachedRefusalBlocksAnotherClientWithoutARequest() async throws {
    let relay = FakeRelay()
    let defaults = UserDefaults(suiteName: EntityID().description)!
    let first = RelayClient(baseURL: relay.baseURL, actorId: EntityID(), defaults: defaults, session: relay.session)
    relay.withState { $0.upgradeRequired = true }
    await #expect(throws: RelayError.upgradeRequired) { try await first.checkCompatibility() }
    let second = RelayClient(baseURL: relay.baseURL, actorId: EntityID(), defaults: defaults, session: relay.session)
    await #expect(throws: RelayError.upgradeRequired) { try await second.socketRequest() }
    #expect(relay.withState { $0.requests == ["GET /api/client"] })
}

@Test func simultaneousFirstRequestsShareOneCompatibilityCheck() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<12 { group.addTask { try await client.requireServerAccess() } }
        try await group.waitForAll()
    }
    #expect(relay.withState { $0.requests == ["GET /api/client"] })
}

@Test func anOlderPolicyResponseCannotClearANewerUpgradeRefusal() {
    let policy = RelayCompatibility(baseURL: URL(string: "https://relay.test")!, appVersion: "1.0",
                                    defaults: UserDefaults(suiteName: EntityID().description)!)
    let beforeRequest = policy.revision
    policy.record(minimumVersion: "2.0", refused: true)
    policy.record(minimumVersion: nil, ifUnchanged: beforeRequest)
    #expect(policy.requiresUpgrade)
    #expect(policy.minimumVersion == "2.0")
    policy.record(minimumVersion: nil, ifUnchanged: policy.revision)
    #expect(!policy.requiresUpgrade)
}
