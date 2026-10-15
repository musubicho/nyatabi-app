import LedgerDomain
import LedgerPersistence
import LedgerSync
import XCTest
@testable import Nyatabi

@MainActor
final class GroupLocationRowTests: XCTestCase {
    private let ledger = EntityID(rawValue: 77)
    private let me = GroupIdentity(deviceId: EntityID(rawValue: 1), userId: nil)
    private let start = Date(timeIntervalSince1970: 1_791_700_000)

    private func message(_ location: GroupLocation?, kind: GroupMessage.Kind, device: Int64 = 2, recalled: Bool = false) -> GroupMessage {
        GroupMessage(id: EntityID(rawValue: 10), ledgerId: ledger, ordinal: 1, seq: 1, senderUserId: nil, senderDeviceId: EntityID(rawValue: device),
                     senderParticipantId: "p2", senderName: "Shiro", kind: kind, body: "", mentions: [], replyTo: nil, images: [], reactions: [:],
                     createdAt: start, editedAt: nil, deletedAt: recalled ? start : nil, location: location)
    }

    private func live(minutes: Double = 60, stoppedAfter: Double? = nil) -> GroupLive {
        GroupLive(startedAt: start, expiresAt: start.addingTimeInterval(minutes * 60), stoppedAt: stoppedAfter.map { start.addingTimeInterval($0 * 60) })
    }

    func testPreviewNamesTheStaticPlaceAndMarksLiveLocation() {
        let place = message(.point(GroupPoint(lat: 35, lng: 135, name: "Fushimi Inari")), kind: .location)
        XCTAssertEqual(GroupRow.preview(of: place), "[Location] Fushimi Inari")
        XCTAssertEqual(GroupRow.preview(of: message(.point(GroupPoint(lat: 35, lng: 135, accuracy: 8)), kind: .location)), "[Location]")
        XCTAssertEqual(GroupRow.preview(of: message(.live(live()), kind: .liveLocation)), "[Live Location]")
        XCTAssertEqual(GroupRow.preview(of: message(nil, kind: .location, recalled: true)), "Message recalled")
    }

    func testRowsCarryTheLocationAndWhoseFixToFollow() {
        let point = GroupLocation.point(GroupPoint(lat: 35, lng: 135, name: "Inari"))
        let place = GroupRow(message: message(point, kind: .location), people: GroupPeople(), me: me, quoted: nil)
        XCTAssertEqual(place.location, point)
        XCTAssertEqual(place.senderDeviceId, EntityID(rawValue: 2))
        XCTAssertFalse(place.fromThisDevice)

        let recalled = GroupRow(message: message(nil, kind: .location, recalled: true), people: GroupPeople(), me: me, quoted: nil)
        XCTAssertTrue(recalled.recalled)
        XCTAssertNil(recalled.location)

        let mine = GroupRow(message: message(.live(live()), kind: .liveLocation, device: 1), people: GroupPeople(), me: me, quoted: nil)
        XCTAssertTrue(mine.fromThisDevice)
        XCTAssertEqual(mine.location, .live(live()))

        let quoting = GroupRow(message: message(nil, kind: .text), people: GroupPeople(), me: me, quoted: message(point, kind: .location))
        XCTAssertEqual(quoting.quote?.text, "[Location] Inari")
    }

    func testDraftRowsShowTheQueuedPlace() {
        let point = GroupLocation.point(GroupPoint(lat: 35, lng: 135))
        let draft = GroupDraft(id: EntityID(rawValue: 9), ledgerId: ledger, body: "", mentions: [], replyTo: nil, images: [], participantId: "p1",
                               senderName: "innei", createdAt: start, kind: .location, location: point)
        let row = GroupRow(draft: draft, people: GroupPeople(), me: me, directory: FileManager.default.temporaryDirectory, quoted: nil)
        XCTAssertEqual(row.location, point)
        XCTAssertTrue(row.fromThisDevice)
        XCTAssertEqual(row.status, .sending)
    }

    func testRemainingTimeAndProgressCountDown() {
        let status = GroupLiveStatus(live: live(minutes: 120), fixAt: start.addingTimeInterval(47 * 60), now: start.addingTimeInterval(48 * 60))
        XCTAssertFalse(status.ended)
        XCTAssertEqual(status.remaining, 72 * 60, accuracy: 0.5)
        XCTAssertEqual(status.progress, 0.6, accuracy: 0.001)
        XCTAssertEqual(status.updatedAgo ?? -1, 60, accuracy: 0.5)
        XCTAssertEqual(status.subtitle, "Updated just now")
        XCTAssertNotNil(status.remainingText)
        XCTAssertTrue(status.remainingLabel?.hasSuffix(" remaining") == true)
    }

    func testAnOldFixSaysWhenItWasUpdated() {
        let status = GroupLiveStatus(live: live(), fixAt: start.addingTimeInterval(10 * 60), now: start.addingTimeInterval(16 * 60))
        XCTAssertTrue(status.subtitle.hasPrefix("Updated 6"))
        XCTAssertTrue(status.subtitle.hasSuffix(" ago"))
        XCTAssertEqual(GroupLiveStatus(live: live(), fixAt: nil, now: start).subtitle, "Waiting for location")
    }

    func testStoppedOrExpiredShareHasEnded() {
        let stopped = GroupLiveStatus(live: live(stoppedAfter: 20), fixAt: nil, now: start.addingTimeInterval(30 * 60))
        XCTAssertTrue(stopped.ended)
        XCTAssertEqual(stopped.endedAt, start.addingTimeInterval(20 * 60))
        XCTAssertEqual(stopped.remaining, 0)
        XCTAssertEqual(stopped.progress, 0)
        XCTAssertTrue(stopped.subtitle.hasPrefix("Ended at "))
        XCTAssertNil(stopped.remainingText)

        let expired = GroupLiveStatus(live: live(minutes: 15), fixAt: nil, now: start.addingTimeInterval(15 * 60))
        XCTAssertTrue(expired.ended)
        XCTAssertEqual(expired.endedAt, start.addingTimeInterval(15 * 60))
    }

    func testAnEndedShareKeepsTheLastFixFromBeforeItEnded() {
        let share = live(stoppedAfter: 20)
        let before = CompanionFix(latitude: 35, longitude: 135, accuracy: 5, at: start.addingTimeInterval(19 * 60), live: true)
        let after = CompanionFix(latitude: 35.1, longitude: 135.1, accuracy: 5, at: start.addingTimeInterval(40 * 60))
        let later = start.addingTimeInterval(45 * 60)
        XCTAssertEqual(GroupLiveStatus.displayFix(current: before, remembered: nil, live: share, now: later), before)
        XCTAssertEqual(GroupLiveStatus.displayFix(current: after, remembered: before, live: share, now: later), before)
        XCTAssertNil(GroupLiveStatus.displayFix(current: after, remembered: nil, live: share, now: later))
        XCTAssertEqual(GroupLiveStatus.displayFix(current: after, remembered: before, live: live(), now: start.addingTimeInterval(40 * 60)), after)
    }
}
