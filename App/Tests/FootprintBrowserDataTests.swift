import LedgerDomain
import XCTest
@testable import Nyatabi

final class FootprintBrowserDataTests: XCTestCase {
    private func at(_ date: String, _ time: String) -> Date { LocalClock.instant(date, time, "Asia/Tokyo")! }

    private func visit(_ id: String, _ city: String, from: (String, String), to: (String, String), decision: FootprintVisit.Decision = .visited) -> FootprintVisit {
        FootprintVisit(id: id, startedAt: at(from.0, from.1), endedAt: at(to.0, to.1), center: GeoPoint(latitude: 35, longitude: 135.7), hasStay: true,
                       countryCode: "JP", city: city, timeZoneIdentifier: "Asia/Tokyo", decision: decision)
    }

    private var data: FootprintBrowserData {
        FootprintBrowserData(visits: [
            visit("1", "Kyoto", from: ("2026-10-10", "09:00"), to: ("2026-10-11", "18:00")),
            visit("2", "Kyoto", from: ("2026-10-16", "08:00"), to: ("2026-10-16", "20:00")),
            visit("3", "Osaka", from: ("2026-08-01", "10:00"), to: ("2026-08-01", "16:00")),
            visit("4", "Nagoya", from: ("2026-10-16", "12:00"), to: ("2026-10-16", "12:30"), decision: .transit),
        ])
    }

    private var lastWeek: DateInterval { DateInterval(start: at("2026-10-11", "00:00"), end: at("2026-10-18", "00:00")) }

    func testCitiesAndTransitFollowTheRange() {
        XCTAssertEqual(Set(data.cities(in: lastWeek).map(\.city)), ["Kyoto"])
        XCTAssertEqual(data.transitCities(in: lastWeek).map(\.city), ["Nagoya"])
    }

    func testDaysOnlyCountLocalDaysInsideTheRange() {
        XCTAssertEqual(data.days(cityID: "JP|Kyoto", range: lastWeek), ["2026-10-11", "2026-10-16"])
        XCTAssertEqual(data.days(cityID: "JP|Kyoto", range: nil), ["2026-10-10", "2026-10-11", "2026-10-16"])
    }

    func testStayDatesAreClippedToTheRange() {
        let stays = data.stays(cityID: "JP|Kyoto", range: lastWeek)
        XCTAssertEqual(Set(stays.flatMap { FootprintBrowserData.dates(of: $0, in: lastWeek) }), ["2026-10-11", "2026-10-16"])
    }

    func testVisitsOutsideARollingWindowStayOut() {
        let window = DateInterval(start: at("2026-10-16", "09:00"), end: at("2026-10-17", "09:00"))
        let data = FootprintBrowserData(visits: [
            visit("early", "Osaka", from: ("2026-10-16", "07:00"), to: ("2026-10-16", "08:00")),
            visit("inside", "Kyoto", from: ("2026-10-16", "12:00"), to: ("2026-10-16", "13:00")),
        ])
        XCTAssertEqual(data.visits(in: window).map(\.id), ["inside"])
    }
}
