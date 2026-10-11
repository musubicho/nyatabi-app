import GRDB
import LedgerDomain
import LedgerPersistence
import XCTest
@testable import Nyatabi

final class GroupChatEntryTests: XCTestCase {
    private let me = EntityID()
    private var store: LedgerStore!

    override func setUpWithError() throws {
        store = try LedgerStore.inMemory(actorId: me)
    }

    private func offers(_ ledgerId: EntityID) throws -> Bool {
        try store.writer.read { [me] in try LedgerViewController.offersGroupChat($0, ledgerId: ledgerId, me: me) }
    }

    private func companionJoins(_ ledgerId: EntityID, participant: EntityID) throws {
        try store.writer.write { db in
            try Member(id: EntityID(), ledgerId: ledgerId, participantId: participant, actorId: EntityID(), role: .editor,
                       createdAt: Date(), updatedAt: Date(), version: 1, createdBy: me, updatedBy: me).insert(db)
        }
    }

    func testATripOffersGroupChatOnlyOnceACompanionHasJoined() throws {
        let (trip, mine) = try store.createLedger(name: "Kyoto", currency: "JPY", startsOn: "2026-10-01", endsOn: "2026-10-05", myName: "innei")
        XCTAssertFalse(try offers(trip.id))
        try store.markShared(ledgerId: trip.id)
        try store.markGroupShared(ledgerId: trip.id)
        XCTAssertFalse(try offers(trip.id))
        let neko = try store.addParticipant(ledgerId: trip.id, name: "neko")
        try companionJoins(trip.id, participant: neko.id)
        XCTAssertTrue(try offers(trip.id))
        try store.archiveLedger(id: trip.id)
        XCTAssertTrue(try offers(trip.id))
        try store.setSyncState(ledgerId: trip.id, .removed)
        XCTAssertFalse(try offers(trip.id))
    }

    func testMyOtherDeviceIsNotACompanion() throws {
        let (trip, mine) = try store.createLedger(name: "Kyoto", currency: "JPY", startsOn: "2026-10-01", endsOn: "2026-10-05", myName: "innei")
        try store.markShared(ledgerId: trip.id)
        try store.markGroupShared(ledgerId: trip.id)
        try companionJoins(trip.id, participant: mine.id)
        XCTAssertFalse(try offers(trip.id))
    }

    func testAnEverydayLedgerNeverOffersGroupChat() throws {
        let (ledger, _) = try store.createLedger(name: "Home", type: "daily", currency: "JPY", myName: "innei")
        try store.markShared(ledgerId: ledger.id)
        try store.markGroupShared(ledgerId: ledger.id)
        try companionJoins(ledger.id, participant: try store.addParticipant(ledgerId: ledger.id, name: "neko").id)
        XCTAssertFalse(try offers(ledger.id))
    }
}
