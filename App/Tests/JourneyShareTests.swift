import LedgerDomain
import XCTest
@testable import Nyatabi

final class JourneyShareTests: XCTestCase {
    func testShareLinksNeverAcceptOtherHostsOrPathInjection() throws {
        let token = String(repeating: "a", count: 43)
        XCTAssertEqual(JourneyShareLink.token(from: JourneyShareLink.url(token: token)), token)
        XCTAssertEqual(JourneyShareLink.token(from: try XCTUnwrap(URL(string: "nyatabi://journey?token=\(token)"))), token)
        for raw in ["https://evil.example/s/\(token)", "http://api.nyatabi.app/s/\(token)",
                    "https://api.nyatabi.app/s/\(token)/extra", "nyatabi://journey?token=../../private", "https://api.nyatabi.app/join/\(token)"] {
            XCTAssertNil(JourneyShareLink.token(from: try XCTUnwrap(URL(string: raw))))
        }
    }

    func testSingleDayKeepsOvernightStayAndArrivalWithoutAddingOtherDays() throws {
        let json = """
        {"name":"Trip","timeZone":"Asia/Tokyo","date":"2026-10-02","startsOn":"2026-10-02","endsOn":"2026-10-02",
         "places":[{"id":"4","name":"Hotel","latitude":35,"longitude":135}],
         "plans":[{"id":"1","kind":"lodging","title":"Stay","placeId":"4","startDate":"2026-10-01","endDate":"2026-10-03"},
                  {"id":"2","kind":"flight","title":"Flight","endPlaceId":"4","startDate":"2026-10-01","endDate":"2026-10-02","endTime":"08:00"}]}
        """
        let share = try JSONDecoder().decode(JourneyShare.self, from: Data(json.utf8))
        XCTAssertEqual(share.days.map(\.date), ["2026-10-02"])
        XCTAssertEqual(Set(share.days.flatMap(\.events).map(\.role)), [.stay, .arrival])
        XCTAssertTrue(share.days.flatMap(\.events).allSatisfy { $0.plan.confirmation == nil && $0.plan.note == nil })
    }

    func testOverviewIncludesBlankDaysBetweenPlans() throws {
        let json = """
        {"name":"Trip","timeZone":"UTC","startsOn":"2026-10-01","endsOn":"2026-10-03","plans":[],"places":[]}
        """
        let share = try JSONDecoder().decode(JourneyShare.self, from: Data(json.utf8))
        XCTAssertEqual(share.days.map(\.date), ["2026-10-01", "2026-10-02", "2026-10-03"])
    }
}
