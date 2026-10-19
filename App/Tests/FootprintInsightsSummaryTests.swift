import LedgerDomain
import XCTest
@testable import Nyatabi

final class FootprintInsightsSummaryTests: XCTestCase {
    private func city(_ name: String, _ country: String, day: Double) -> LifetimeCity {
        let at = Date(timeIntervalSince1970: day * 86_400)
        return LifetimeCity(countryCode: country, city: name, firstAt: at, lastAt: at, center: GeoPoint(latitude: 0, longitude: 0))
    }

    func testEachYearCountsItsDaysByKindIncludingEmptyYears() {
        var insights = FootprintInsights()
        insights.days = ["2025-02-06": .trip, "2025-02-07": .everyday, "2025-03-01": .everyday, "2024-05-01": .uncertain]
        let years = insights.yearCounts(for: [2026, 2025, 2024])
        XCTAssertEqual(years.map(\.year), [2026, 2025, 2024])
        XCTAssertEqual(years.map(\.total), [0, 3, 1])
        XCTAssertEqual(years[1].trip, 1)
        XCTAssertEqual(years[1].everyday, 2)
        XCTAssertEqual(years[2].uncertain, 1)
    }

    func testCountriesAreListedByTheirFirstVisitWithTheFirstCity() {
        let countries = [city("Osaka", "JP", day: 30), city("Seoul", "KR", day: 20), city("Tokyo", "JP", day: 10), city("Busan", "KR", day: 21)].countries
        XCTAssertEqual(countries.map(\.countryCode), ["JP", "KR"])
        XCTAssertEqual(countries.map(\.first.city), ["Tokyo", "Seoul"])
        XCTAssertEqual(countries.map(\.cities), [2, 2])
    }

    func testTimeSharesFollowTheSceneOrderAndSkipEmptyScenes() {
        var insights = FootprintInsights()
        insights.sceneTime = [.trip: 3_600, .everyday: 10_800]
        let shares = insights.sceneShares
        XCTAssertEqual(shares.map(\.scene), [.everyday, .trip])
        XCTAssertEqual(shares.map(\.fraction), [0.75, 0.25])
    }

    func testInsightsYearsAreGregorianInTheLocalTimeZone() {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        let date = gregorian.date(from: DateComponents(year: 2025, month: 3, day: 3, hour: 12))!
        XCTAssertEqual(InsightsYear.of(date), 2025)
        XCTAssertEqual(InsightsYear.interval(2025)?.start, gregorian.date(from: DateComponents(year: 2025, month: 1, day: 1)))
        XCTAssertEqual(InsightsYear.interval(2025)?.end, gregorian.date(from: DateComponents(year: 2026, month: 1, day: 1)))
    }
}
