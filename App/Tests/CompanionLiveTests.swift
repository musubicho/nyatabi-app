import LedgerDomain
import LedgerPersistence
import XCTest
@testable import Nyatabi

@MainActor
final class CompanionLiveTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private let osaka = EntityID(rawValue: 1)
    private let kyoto = EntityID(rawValue: 2)
    private var sharing: Set<EntityID> = []
    private var stops: [EntityID] = []
    private var changes = 0

    private func make(wait: @escaping @MainActor (Date) async -> Void = { _ in try? await Task.sleep(for: .seconds(3_600)) }) -> CompanionLive {
        let now = now
        return CompanionLive(now: { now }, wait: wait, isSharing: { [unowned self] in sharing.contains($0) },
                             stopReporting: { [unowned self] in stops.append($0) }, changed: { [unowned self] in changes += 1 })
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
        live.start(ledgerId: osaka, until: now.addingTimeInterval(900))
        live.watch(false, ledgerId: osaka)
        XCTAssertEqual(live.ledgers, [osaka])

        live.watch(true, ledgerId: osaka)
        live.stop(ledgerId: osaka)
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

    func testStoppingWithTheSwitchOffClearsTheFixAndWithTheSwitchOnFallsBack() {
        let live = make()
        sharing = [kyoto]
        live.start(ledgerId: osaka, until: now.addingTimeInterval(900))
        live.start(ledgerId: kyoto, until: now.addingTimeInterval(900))
        live.stop(ledgerId: osaka)
        live.stop(ledgerId: kyoto)
        XCTAssertEqual(stops, [osaka])
        XCTAssertTrue(live.shares.isEmpty)
    }

    func testAStopFromAnotherDeviceEndsReportingAndAStaleRowDoesNotRestartIt() {
        let live = make()
        live.follow([row(10, in: osaka)])
        live.follow([row(10, in: osaka, stopped: true)])
        XCTAssertTrue(live.shares.isEmpty)
        XCTAssertEqual(stops, [osaka])

        live.follow([row(20, in: kyoto)])
        live.stop(ledgerId: kyoto)
        live.follow([row(20, in: kyoto)])
        XCTAssertTrue(live.shares.isEmpty)
    }

    func testAJustStartedShareSurvivesRowsThatDoNotCarryItYet() {
        let live = make()
        live.start(ledgerId: osaka, until: now.addingTimeInterval(900))
        live.follow([])
        XCTAssertNotNil(live.shares[osaka])
        live.follow([row(30, in: osaka)])
        XCTAssertEqual(live.shares[osaka]?.messageId, EntityID(rawValue: 30))
    }

    func testAShareEndsWhenItExpires() async {
        let live = make { _ in }
        live.start(ledgerId: osaka, until: now.addingTimeInterval(900))
        for _ in 0..<50 where !live.shares.isEmpty { await Task.yield() }
        XCTAssertTrue(live.shares.isEmpty)
        XCTAssertEqual(stops, [osaka])
    }
}
