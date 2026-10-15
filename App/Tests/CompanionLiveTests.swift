import LedgerDomain
import LedgerPersistence
import XCTest
@testable import Nyatabi

@MainActor
final class CompanionLiveTests: XCTestCase {
    private struct Refused: Error {}

    private let now = Date(timeIntervalSince1970: 1_000_000)
    private let osaka = EntityID(rawValue: 1)
    private let kyoto = EntityID(rawValue: 2)
    private var sharing: Set<EntityID> = []
    private var stops: [EntityID] = []
    private var liveStops: [EntityID] = []
    private var refuseLiveStop = false
    private var changes = 0

    private func make(wait: @escaping @MainActor (Date) async -> Void = { _ in try? await Task.sleep(for: .seconds(3_600)) }) -> CompanionLive {
        let now = now
        return CompanionLive(now: { now }, wait: wait, isSharing: { [unowned self] in sharing.contains($0) },
                             stopReporting: { [unowned self] in stops.append($0) },
                             liveStop: { [unowned self] _, id in
                                 if refuseLiveStop { throw Refused() }
                                 liveStops.append(id)
                             },
                             changed: { [unowned self] in changes += 1 })
    }

    private func row(_ id: Int64, in ledgerId: EntityID, expiresIn: TimeInterval = 900, stopped: Bool = false, recalled: Bool = false) -> GroupMessage {
        GroupMessage(id: EntityID(rawValue: id), ledgerId: ledgerId, ordinal: id, seq: id, senderUserId: "me", senderDeviceId: EntityID(rawValue: 9),
                     senderParticipantId: "p", senderName: "Me", kind: .liveLocation, body: "", mentions: [], replyTo: nil, images: [], reactions: [:],
                     createdAt: now, editedAt: nil, deletedAt: recalled ? now : nil,
                     location: .live(GroupLive(startedAt: now.addingTimeInterval(-60), expiresAt: now.addingTimeInterval(expiresIn), stoppedAt: stopped ? now : nil)))
    }

    func testTheMapAndALiveShareAreSeparateSourcesAndEitherKeepsTheTripLive() {
        let live = make()
        live.watch(true, ledgerId: osaka)
        live.follow([row(10, in: osaka)])
        live.watch(false, ledgerId: osaka)
        XCTAssertEqual(live.ledgers, [osaka])

        live.watch(true, ledgerId: osaka)
        live.follow([row(10, in: osaka, stopped: true)])
        XCTAssertEqual(live.ledgers, [osaka])
        live.watch(false, ledgerId: osaka)
        XCTAssertEqual(live.ledgers, [])
    }

    func testRestoringFromTheCacheResumesOnlyActiveLiveLocations() {
        let live = make()
        let active = row(10, in: osaka)
        live.follow([active, row(11, in: kyoto, expiresIn: -1), row(12, in: kyoto, stopped: true), row(13, in: kyoto, recalled: true)])
        XCTAssertEqual(live.shares, [osaka: CompanionLive.Share(until: now.addingTimeInterval(900), messageId: active.id)])
        XCTAssertEqual(changes, 1)
    }

    func testStopAsksTheServerAndReportingEndsOnlyWhenTheStoppedRowArrives() async throws {
        let live = make()
        live.follow([row(10, in: osaka)])
        try await live.stop(ledgerId: osaka)
        XCTAssertEqual(liveStops, [EntityID(rawValue: 10)])
        XCTAssertNotNil(live.shares[osaka])
        live.follow([row(10, in: osaka, stopped: true)])
        XCTAssertTrue(live.shares.isEmpty)
    }

    func testARefusedStopKeepsReporting() async {
        let live = make()
        live.follow([row(10, in: osaka)])
        refuseLiveStop = true
        do {
            try await live.stop(ledgerId: osaka)
            XCTFail("Expected the stop to be refused")
        } catch {}
        XCTAssertNotNil(live.shares[osaka])
        XCTAssertTrue(stops.isEmpty)
    }

    func testStoppingBeforeTheShareIsTrackedFailsLoudly() async {
        let live = make()
        do {
            try await live.stop(ledgerId: osaka)
            XCTFail("Expected the stop to fail")
        } catch {
            XCTAssertEqual(error as? CompanionLive.StopError, .notSharing)
        }
        XCTAssertTrue(liveStops.isEmpty)
    }

    func testAnEndedShareClearsTheFixOnlyWhenTheSwitchIsOff() {
        let live = make()
        sharing = [kyoto]
        live.follow([row(10, in: osaka), row(20, in: kyoto)])
        live.follow([row(10, in: osaka, stopped: true), row(20, in: kyoto, recalled: true)])
        XCTAssertEqual(stops, [osaka])
        XCTAssertTrue(live.shares.isEmpty)
    }

    func testAShareThatEndedWhileTheAppWasClosedClearsTheFixOnceOnLaunch() {
        let live = make()
        let nara = EntityID(rawValue: 3)
        let kobe = EntityID(rawValue: 4)
        let himeji = EntityID(rawValue: 5)
        sharing = [kyoto]
        live.follow([row(10, in: osaka, expiresIn: -60), row(20, in: kyoto, stopped: true), row(30, in: nara, recalled: true),
                     row(40, in: kobe, expiresIn: -25 * 3_600), row(50, in: himeji, stopped: true), row(51, in: himeji)])
        XCTAssertEqual(stops, [osaka, nara])
        XCTAssertEqual(Set(live.shares.keys), [himeji])

        live.follow([row(10, in: osaka, expiresIn: -60), row(30, in: nara, recalled: true)])
        XCTAssertEqual(stops, [osaka, nara, himeji])
    }

    func testANewerLiveLocationReplacesTheOlderOne() {
        let live = make()
        live.follow([row(10, in: osaka)])
        live.follow([row(10, in: osaka, stopped: true), row(11, in: osaka, expiresIn: 3_600)])
        XCTAssertEqual(live.shares[osaka], CompanionLive.Share(until: now.addingTimeInterval(3_600), messageId: EntityID(rawValue: 11)))
        XCTAssertTrue(stops.isEmpty)
    }

    func testAShareEndsWhenItExpires() async {
        let live = make { _ in }
        live.follow([row(10, in: osaka)])
        for _ in 0..<50 where !live.shares.isEmpty { await Task.yield() }
        XCTAssertTrue(live.shares.isEmpty)
        XCTAssertEqual(stops, [osaka])
    }

    func testAnOwnLiveShareMakesATripReportableRegardlessOfTheSwitchAndTheWindow() {
        let all: Set<EntityID> = [osaka, kyoto]
        func reportable(windows: Set<EntityID>, shares: Set<EntityID>, sharing: Set<EntityID>, companions: Set<EntityID>? = nil) -> Set<EntityID> {
            CompanionLocations.reportable(windows: windows, shares: shares, synced: all, isSharing: sharing.contains, hasCompanions: (companions ?? all).contains)
        }
        XCTAssertEqual(reportable(windows: all, shares: [], sharing: [kyoto]), [kyoto])
        XCTAssertEqual(reportable(windows: [], shares: [], sharing: all), [])
        XCTAssertEqual(reportable(windows: [], shares: [osaka], sharing: []), [osaka])
        XCTAssertEqual(reportable(windows: [kyoto], shares: [osaka], sharing: []), [osaka])
        XCTAssertEqual(reportable(windows: [], shares: [osaka], sharing: [], companions: []), [])
        XCTAssertEqual(CompanionLocations.reportable(windows: [], shares: [osaka], synced: [], isSharing: { _ in true }, hasCompanions: { _ in true }), [])
    }
}
