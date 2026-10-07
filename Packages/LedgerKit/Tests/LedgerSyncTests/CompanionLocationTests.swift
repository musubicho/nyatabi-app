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
