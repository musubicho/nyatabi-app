import Foundation
import LedgerDomain
import Testing

@Suite struct FootprintBackfillTests {
    private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
    // 2026-12-25 00:00 in Tokyo.
    private let day = Date(timeIntervalSince1970: 1_798_124_400)

    private func stay(_ from: Double, _ to: Double, role: FootprintRole = .visit, lat: Double = 34.67) -> FootprintSegment {
        FootprintSegment(kind: .stay, range: DateInterval(start: day.addingTimeInterval(from * 3600), end: day.addingTimeInterval(to * 3600)),
                         center: GeoPoint(latitude: lat, longitude: 135.5), scene: .trip, role: role, evidence: .stopped)
    }

    @Test func aStayWithASpendNearItCountsAsRecorded() {
        let coffee = stay(9, 9.6), lunch = stay(12.2, 13.1), dessert = stay(15.3, 15.9)
        let result = FootprintBackfill.split([dessert, lunch, coffee], spends: [.init(at: day.addingTimeInterval(13.25 * 3600))], timeZone: tokyo)
        #expect(result.open == [dessert, coffee])
        #expect(result.recorded.map(\.stay) == [lunch] && result.recorded.map(\.expenseIndex) == [0])
    }

    // Lunch logged at 15:00 but placed at the restaurant still covers the 12:00 stay; one 1 km away on the same day does not.
    @Test func aSameDaySpendWithin150MetresCountsAsRecorded() {
        let lunch = stay(12, 12.8), cafe = stay(16, 16.5, lat: 34.68)
        let near = FootprintBackfill.Spend(at: day.addingTimeInterval(15 * 3600), point: GeoPoint(latitude: 34.6705, longitude: 135.5))
        let yesterday = FootprintBackfill.Spend(at: day.addingTimeInterval(-6 * 3600), point: GeoPoint(latitude: 34.68, longitude: 135.5))
        let result = FootprintBackfill.split([cafe, lunch], spends: [yesterday, near], timeZone: tokyo)
        #expect(result.open == [cafe] && result.recorded.map(\.expenseIndex) == [1])
    }

    @Test func homeTransitAndOvernightStaysAreNotAskedAbout() {
        let home = stay(7, 8.5, role: .residence), station = stay(10, 10.3, role: .transit), hotel = stay(21, 31), shop = stay(16, 16.5)
        #expect(FootprintBackfill.split([hotel, shop, station, home], spends: [], timeZone: tokyo).open == [shop])
    }

    @Test func onlyTheNewestTenAreAsked() {
        let stays = (0..<12).reversed().map { stay(Double($0), Double($0) + 0.5) }
        let open = FootprintBackfill.split(stays, spends: [], timeZone: tokyo).open
        #expect(open.count == 10 && open.first == stays.first && open.last == stays[9])
    }
}
