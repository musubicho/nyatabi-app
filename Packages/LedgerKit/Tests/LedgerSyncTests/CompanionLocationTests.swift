import Foundation
import LedgerDomain
@testable import LedgerSync
import Testing

@Test func aCompanionLocationEventCarriesTheFix() throws {
    let ledger = EntityID(), device = EntityID()
    var parser = SyncEventParser()
    #expect(parser.feed("event: location") == nil)
    let event = parser.feed(#"data: {"ledgerId":"\#(ledger)","deviceId":"\#(device)","latitude":34.6687,"longitude":135.5013,"accuracy":35,"at":"2026-10-07T12:00:00.000Z"}"#)
    let at = Date(timeIntervalSince1970: 1_791_374_400)
    #expect(event == .location(CompanionUpdate(ledgerId: ledger, deviceId: device, fix: CompanionFix(latitude: 34.6687, longitude: 135.5013, accuracy: 35, at: at))))
}

@Test func aStoppedCompanionArrivesWithoutAFix() {
    let ledger = EntityID(), device = EntityID()
    var parser = SyncEventParser()
    _ = parser.feed("event: location")
    #expect(parser.feed(#"data: {"ledgerId":"\#(ledger)","deviceId":"\#(device)","removed":true}"#) == .location(CompanionUpdate(ledgerId: ledger, deviceId: device, fix: nil)))
}

@Test func aFixGoesOverTheWireAsAnInstantInUTC() {
    let fix = CompanionFix(latitude: 1, longitude: 2, accuracy: 3, at: Date(timeIntervalSince1970: 1_791_374_400.25))
    #expect(fix.wireTimestamp == "2026-10-07T12:00:00.250Z")
}

@Test func aFixFromAnOpenMapArrivesMarkedLive() {
    let ledger = EntityID(), device = EntityID()
    var parser = SyncEventParser()
    _ = parser.feed("event: location")
    let event = parser.feed(#"data: {"ledgerId":"\#(ledger)","deviceId":"\#(device)","latitude":1,"longitude":2,"accuracy":3,"at":"2026-10-07T12:00:00.000Z","live":true}"#)
    guard case let .location(update) = event else { Issue.record("no location"); return }
    #expect(update.fix?.live == true)
}

@Test func sharingFromAnOpenMapSendsTheLiveFlag() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let ledger = EntityID()
    _ = try await client.ensureLedger(ledger, shared: true)
    try await client.shareLocation(ledgerId: ledger, fix: CompanionFix(latitude: 1, longitude: 2, accuracy: 3, at: Date(), live: true))
    #expect(relay.withState { $0.sharedLocations.first?["live"] as? Bool } == true)
}

@Test func locateTellsACooldownFromTheDailyLimit() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let ledger = EntityID(), companion = EntityID()
    _ = try await client.ensureLedger(ledger, shared: true)
    #expect(try await client.locate(ledgerId: ledger, deviceId: companion) == .sent)
    relay.withState { $0.locateReply = (200, "", false) }
    #expect(try await client.locate(ledgerId: ledger, deviceId: companion) == .unreachable)
    relay.withState { $0.locateReply = (429, "LOCATE_THROTTLED", false) }
    #expect(try await client.locate(ledgerId: ledger, deviceId: companion) == .cooldown)
    relay.withState { $0.locateReply = (429, "LOCATE_LIMIT_REACHED", false) }
    #expect(try await client.locate(ledgerId: ledger, deviceId: companion) == .limitReached)
}

@Test func refreshingSaysHowManyCompanionsWereWoken() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let ledger = EntityID()
    _ = try await client.ensureLedger(ledger, shared: true)
    relay.withState { $0.refreshWoken = 2 }
    #expect(try await client.refreshLocations(ledgerId: ledger) == 2)
}
