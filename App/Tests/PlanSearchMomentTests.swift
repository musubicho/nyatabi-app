import LedgerDomain
import XCTest
@testable import Nyatabi

@MainActor
final class PlanSearchMomentTests: XCTestCase {
    private func plan(date: String?, time: String?) -> Plan {
        Plan(id: EntityID(), draft: PlanDraft(ledgerId: EntityID(), kind: .meal, title: "Ichiran", startDate: date, startTime: time, timeZone: "Asia/Tokyo"),
             createdAt: Date(), updatedAt: Date(), version: 1, createdBy: EntityID(), updatedBy: EntityID())
    }

    func testAPlanWithAStartTimeSearchesAtThatTimeWithTheMessagePosition() {
        let run = EntityID()
        let moment = AcceptedPlaces.searchMoment(plan(date: "2026-12-25", time: "19:30"), timeZone: "Asia/Tokyo", runId: run)
        XCTAssertEqual(moment.runId, run)
        XCTAssertEqual(moment.occurredAt, ISO8601DateFormatter().date(from: "2026-12-25T10:30:00Z"))
    }

    func testAPlanWithoutATimeNeverUsesTheMessagePosition() {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        for undated in [plan(date: "2026-12-25", time: nil), plan(date: nil, time: nil)] {
            let moment = AcceptedPlaces.searchMoment(undated, timeZone: "Asia/Tokyo", runId: EntityID(), now: now)
            XCTAssertNil(moment.runId)
            XCTAssertEqual(moment.occurredAt, now)
        }
    }
}
