import CoreLocation
import LedgerDomain
import LedgerPersistence
import LedgerSync
import XCTest
@testable import Nyatabi

@MainActor
final class GroupLiveBannerStateTests: XCTestCase {
    private let ledger = EntityID(rawValue: 77)
    private let me = GroupIdentity(deviceId: EntityID(rawValue: 1), userId: "me")
    private let now = Date(timeIntervalSince1970: 1_791_700_000)

    private func people() -> GroupPeople {
        let names = [("p1", "innei", "neko"), ("p2", "Xiaolin", "shiba"), ("p3", "Mika", nil), ("p4", "Taro", nil), ("p5", "Shiro", nil)]
        let participants = names.enumerated().map { index, person in
            Participant(id: EntityID(rawValue: 500 + Int64(index)), ledgerId: ledger, name: person.1, avatar: person.2, createdAt: now, updatedAt: now,
                        version: 1, createdBy: me.deviceId, updatedBy: me.deviceId)
        }
        return GroupPeople(participants: Dictionary(uniqueKeysWithValues: zip(names.map(\.0), participants)), me: "p1")
    }

    private func live(_ id: Int64, from participant: String, device: Int64, user: String? = nil, startedAgo: Double = 10, endsIn minutes: Double,
                      stopped: Bool = false, recalled: Bool = false) -> GroupMessage {
        GroupMessage(id: EntityID(rawValue: id), ledgerId: ledger, ordinal: id, seq: id, senderUserId: user, senderDeviceId: EntityID(rawValue: device),
                     senderParticipantId: participant, senderName: participant, kind: .liveLocation, body: "", mentions: [], replyTo: nil, images: [],
                     reactions: [:], createdAt: now, editedAt: nil, deletedAt: recalled ? now : nil,
                     location: .live(GroupLive(startedAt: now.addingTimeInterval(-startedAgo * 60), expiresAt: now.addingTimeInterval(minutes * 60),
                                               stoppedAt: stopped ? now : nil)))
    }

    private func state(_ messages: [GroupMessage], at date: Date? = nil) -> GroupLiveBannerState? {
        GroupLiveBannerState(messages: messages, people: people(), me: me, now: date ?? now)
    }

    func testNoBannerWithoutAnActiveShare() {
        XCTAssertNil(state([]))
        XCTAssertNil(state([live(1, from: "p2", device: 2, endsIn: 30, stopped: true), live(2, from: "p3", device: 3, endsIn: 30, recalled: true)]))
        XCTAssertNil(state([live(3, from: "p2", device: 2, endsIn: 30)], at: now.addingTimeInterval(30 * 60)))
    }

    func testOthersComeFirstInStartOrderAndIAmLast() throws {
        let banner = try XCTUnwrap(state([
            live(1, from: "p1", device: 1, startedAgo: 40, endsIn: 42),
            live(2, from: "p3", device: 3, startedAgo: 5, endsIn: 20),
            live(3, from: "p2", device: 2, startedAgo: 30, endsIn: 60),
        ]))
        XCTAssertEqual(banner.sharers.map(\.name), ["Xiaolin", "Mika", "innei"])
        XCTAssertEqual(banner.sharers.map(\.avatar), ["shiba", nil, "neko"])
        XCTAssertEqual(banner.title, "Xiaolin, Mika, you are sharing location")
        XCTAssertEqual(banner.detail, "Yours: 42 min left · Tap to view the map")
        XCTAssertEqual(banner.devices, [EntityID(rawValue: 1), EntityID(rawValue: 2), EntityID(rawValue: 3)])
        XCTAssertTrue(banner.canStop)
    }

    func testWithoutMyShareItShowsWhoeverEndsFirst() throws {
        let banner = try XCTUnwrap(state([live(1, from: "p2", device: 2, endsIn: 90), live(2, from: "p3", device: 3, endsIn: 12)]))
        XCTAssertEqual(banner.title, "Xiaolin, Mika are sharing location")
        XCTAssertEqual(banner.detail, "Mika: 12 min left · Tap to view the map")
        XCTAssertFalse(banner.canStop)
    }

    func testSingleSharerTitles() throws {
        XCTAssertEqual(try XCTUnwrap(state([live(1, from: "p2", device: 2, endsIn: 30)])).title, "Xiaolin is sharing location")
        let mine = try XCTUnwrap(state([live(1, from: "p1", device: 1, endsIn: 75)]))
        XCTAssertEqual(mine.title, "You're sharing your location")
        XCTAssertEqual(mine.detail, "Yours: 1 hr, 15 min left · Tap to view the map")
    }

    func testManySharersAreCountedButOnlyThreeAvatarsAreShown() throws {
        let banner = try XCTUnwrap(state((2...5).map { live(Int64($0), from: "p\($0)", device: Int64($0), endsIn: 30) }))
        XCTAssertEqual(banner.title, "4 people are sharing location")
        XCTAssertEqual(GroupLiveBannerState.maxShown, 3)
    }

    func testMyShareFromAnotherDeviceIsMineButCannotBeStoppedHere() throws {
        let banner = try XCTUnwrap(state([live(1, from: "p1", device: 9, user: "me", endsIn: 30)]))
        XCTAssertEqual(banner.title, "You're sharing your location")
        XCTAssertFalse(banner.canStop)
    }

    func testTwoRowsFromOnePersonCountOnceWithTheLaterEnd() throws {
        let banner = try XCTUnwrap(state([live(1, from: "p2", device: 2, startedAgo: 20, endsIn: 10), live(2, from: "p2", device: 7, startedAgo: 5, endsIn: 50)]))
        XCTAssertEqual(banner.sharers.count, 1)
        XCTAssertEqual(banner.detail, "Xiaolin: 50 min left · Tap to view the map")
        XCTAssertEqual(banner.devices, [EntityID(rawValue: 2), EntityID(rawValue: 7)])
    }

    func testNextUpdateIsTheNextMinuteTickOrTheEarliestEnd() throws {
        let ticking = try XCTUnwrap(state([live(1, from: "p1", device: 1, endsIn: 42.5), live(2, from: "p2", device: 2, endsIn: 60)]))
        XCTAssertEqual(ticking.detail, "Yours: 43 min left · Tap to view the map")
        XCTAssertEqual(ticking.nextUpdate, now.addingTimeInterval(30))

        let ending = try XCTUnwrap(state([live(1, from: "p1", device: 1, endsIn: 42.5), live(2, from: "p2", device: 2, endsIn: 0.25)]))
        XCTAssertEqual(ending.nextUpdate, now.addingTimeInterval(15))

        let lastMinute = try XCTUnwrap(state([live(1, from: "p2", device: 2, endsIn: 0.5)]))
        XCTAssertEqual(lastMinute.detail, "Xiaolin: 1 min left · Tap to view the map")
        XCTAssertEqual(lastMinute.nextUpdate, now.addingTimeInterval(30))
        XCTAssertNil(state([live(1, from: "p2", device: 2, endsIn: 0.5)], at: lastMinute.nextUpdate))
    }

    func testAnExpiryOnAMinuteBoundaryNeverSchedulesTheNextUpdateAtNow() throws {
        let exact = try XCTUnwrap(state([live(1, from: "p1", device: 1, endsIn: 2)]))
        XCTAssertEqual(exact.detail, "Yours: 2 min left · Tap to view the map")
        XCTAssertEqual(exact.nextUpdate, now.addingTimeInterval(60))

        let hair = try XCTUnwrap(state([live(1, from: "p1", device: 1, endsIn: 2 + 1e-9)]))
        XCTAssertEqual(hair.detail, "Yours: 2 min left · Tap to view the map")
        XCTAssertGreaterThan(hair.nextUpdate.timeIntervalSince(now), 59)

        let later = try XCTUnwrap(state([live(1, from: "p1", device: 1, endsIn: 2)], at: exact.nextUpdate))
        XCTAssertEqual(later.detail, "Yours: 1 min left · Tap to view the map")
        XCTAssertEqual(later.nextUpdate, now.addingTimeInterval(120))
    }

    func testMapFocusFitsTheFocusedFixesOrFallsBackToEveryone() {
        func companion(_ id: Int64, fix: Double?) -> CompanionLocations.Companion {
            CompanionLocations.Companion(id: EntityID(rawValue: id), name: "c\(id)", avatar: nil,
                                         fix: fix.map { CompanionFix(latitude: $0, longitude: 135, accuracy: 10, at: now, live: true) })
        }
        let companions = [companion(2, fix: 35), companion(3, fix: 36), companion(4, fix: nil)]
        XCTAssertEqual(CompanionLocations.coordinates(of: companions, focus: [EntityID(rawValue: 3)]).map(\.latitude), [36])
        XCTAssertEqual(CompanionLocations.coordinates(of: companions, focus: [EntityID(rawValue: 4), me.deviceId]).map(\.latitude), [35, 36])
        XCTAssertEqual(CompanionLocations.coordinates(of: companions, focus: []).map(\.latitude), [35, 36])
    }

    func testForgettingTheAccountClearsEveryRememberedFix() {
        let locations = CompanionLocations()
        let device = EntityID(rawValue: 2)
        let fix = CompanionFix(latitude: 35, longitude: 135, accuracy: 10, at: now, live: true)
        locations.apply(CompanionUpdate(ledgerId: ledger, deviceId: device, fix: fix))
        XCTAssertEqual(locations.fixes[ledger]?[device], fix)
        locations.forgetAccount()
        XCTAssertTrue(locations.fixes.isEmpty)
        XCTAssertTrue(locations.ownFixes.isEmpty)
        XCTAssertNil(locations.lastFix(ledgerId: ledger, deviceId: device, atOrBefore: now))
    }
}
