import LedgerDomain
import XCTest
@testable import Nyatabi

final class JourneyShareTests: XCTestCase {
    func testShareLinksNeverAcceptOtherHostsOrPathInjection() throws {
        let token = String(repeating: "a", count: 43)
        XCTAssertEqual(JourneyShareLink.url(token: token).absoluteString,
                       "https://nyatabi.app/s/\(token)")
        XCTAssertEqual(JourneyShareLink.token(from: JourneyShareLink.url(token: token)), token)
        XCTAssertEqual(JourneyShareLink.token(from: try XCTUnwrap(URL(string: "nyatabi://journey?token=\(token)"))), token)
        for host in ["nyatabi.app", "api.nyatabi.app"] {
            XCTAssertEqual(JourneyShareLink.token(from: try XCTUnwrap(URL(string: "https://\(host)/s/\(token)"))), token, host)
            XCTAssertNil(JourneyShareLink.token(from: try XCTUnwrap(URL(string: "https://\(host)/join/\(token)"))), host)
        }
        for raw in ["https://evil.example/s/\(token)", "https://evil.nyatabi.app/s/\(token)",
                    "http://nyatabi.app/s/\(token)", "http://api.nyatabi.app/s/\(token)",
                    "https://nyatabi.app/s/\(token)/extra", "https://api.nyatabi.app/s/\(token)/extra",
                    "nyatabi://journey?token=../../private"] {
            XCTAssertNil(JourneyShareLink.token(from: try XCTUnwrap(URL(string: raw))), raw)
        }
    }

    func testShareLinksRejectShortAndLongTokens() throws {
        let short = String(repeating: "a", count: 31)
        let longest = String(repeating: "a", count: 128)
        let long = String(repeating: "a", count: 129)
        for host in ["nyatabi.app", "api.nyatabi.app"] {
            XCTAssertEqual(JourneyShareLink.token(from: try XCTUnwrap(URL(string: "https://\(host)/s/\(longest)"))), longest, host)
            XCTAssertNil(JourneyShareLink.token(from: try XCTUnwrap(URL(string: "https://\(host)/s/\(short)"))), host)
            XCTAssertNil(JourneyShareLink.token(from: try XCTUnwrap(URL(string: "https://\(host)/s/\(long)"))), host)
        }
    }

    func testAppClipLinksRejectWrongTargetsAndAmbiguousOrInvalidTokens() throws {
        let token = String(repeating: "a", count: 43)
        let base = "https://appclip.apple.com/id?p=dev.innei.musubicho.Clip"
        for raw in ["\(base)&journey=../../private", "\(base)&journey=short", "\(base)&journey=",
                    "\(base)&journey=\(token)&journey=\(token)", "\(base)&p=other.Clip&journey=\(token)",
                    "https://appclip.apple.com/id?p=other.Clip&journey=\(token)",
                    "https://appclip.apple.com/id?journey=\(token)",
                    "https://appclip.apple.com/id?p=dev.innei.musubicho.Clip&token=\(token)",
                    "https://user@appclip.apple.com/id?p=dev.innei.musubicho.Clip&journey=\(token)",
                    "https://appclip.apple.com:443/id?p=dev.innei.musubicho.Clip&journey=\(token)",
                    "http://appclip.apple.com/id?p=dev.innei.musubicho.Clip&journey=\(token)",
                    "https://evil.example/id?p=dev.innei.musubicho.Clip&journey=\(token)",
                    "https://appclip.apple.com/other?p=dev.innei.musubicho.Clip&journey=\(token)"] {
            XCTAssertNil(JourneyShareLink.token(from: try XCTUnwrap(URL(string: raw))), raw)
        }
        let appleURL = try XCTUnwrap(URL(string: "\(base)&journey=\(token)"))
        XCTAssertEqual(JourneyShareLink.token(from: appleURL), token)
        XCTAssertEqual(JourneyShareLink.token(from: try XCTUnwrap(URL(string: "\(base)&journey=\(token)&source=qr"))), token)
        XCTAssertNil(JoinLink.token(from: appleURL))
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
