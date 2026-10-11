import LedgerPersistence
import XCTest
@testable import Nyatabi

final class ReplyBackgroundTaskTests: XCTestCase {
    func testProgressRisesWithEveryEventAndNeverCompletesTheTask() {
        let units = (0...500).map(ReplyBackgroundTask.completedUnits(afterEvents:))
        XCTAssertEqual(units.first, 0)
        XCTAssertEqual(ReplyBackgroundTask.completedUnits(afterEvents: 20), ReplyBackgroundTask.totalUnits / 2)
        XCTAssertTrue(zip(units, units.dropFirst()).allSatisfy { $0 <= $1 })
        XCTAssertTrue(zip(units.prefix(21), units.prefix(21).dropFirst()).allSatisfy { $0 < $1 })
        XCTAssertLessThan(ReplyBackgroundTask.completedUnits(afterEvents: 1_000_000), ReplyBackgroundTask.totalUnits)
    }

    func testOnlyAFailedRunEndsTheTaskAsFailed() {
        XCTAssertTrue(ReplyBackgroundTask.succeeded(.complete))
        XCTAssertTrue(ReplyBackgroundTask.succeeded(.aborted))
        XCTAssertFalse(ReplyBackgroundTask.succeeded(.failed))
    }

    @MainActor
    func testSubtitleReusesTheChatStatusText() {
        XCTAssertEqual(ReplyBackgroundTask.subtitle(for: .thinking), String(localized: "Replying…"))
        XCTAssertEqual(ReplyBackgroundTask.subtitle(for: .tool("propose_plans")), String(localized: "Planning the itinerary…"))
        XCTAssertEqual(ReplyBackgroundTask.subtitle(for: .compacting), String(localized: "Tidying up earlier messages…"))
        XCTAssertEqual(ReplyBackgroundTask.subtitle(for: .reconnecting), String(localized: "Can't reach the server. Retrying…"))
    }

    @MainActor
    func testProtectedReplyDoesNotExposeSearchTermsInTheLiveActivity() {
        XCTAssertEqual(ReplyBackgroundTask.subtitle(for: .working("Searching private receipt details"), hidesDetails: true), String(localized: "Replying…"))
    }
}
