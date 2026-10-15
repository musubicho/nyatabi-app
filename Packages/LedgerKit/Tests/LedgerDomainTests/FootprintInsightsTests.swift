import Foundation
import LedgerDomain
import Testing

private let zone = TimeZone.gmt
private let everything = DateInterval(start: .distantPast, end: .distantFuture)

private func point(_ hour: Double, _ latitude: Double, _ longitude: Double = 121) -> TrackPoint {
    TrackPoint(at: Date(timeIntervalSince1970: hour * 3_600), latitude: latitude, longitude: longitude, accuracy: 10, source: .coarse)
}

private func hours(_ start: Double, _ end: Double) -> DateInterval {
    DateInterval(start: Date(timeIntervalSince1970: start * 3_600), end: Date(timeIntervalSince1970: end * 3_600))
}

private func place(_ kind: FrequentPlace.Kind, _ latitude: Double, _ longitude: Double = 121, state: FrequentPlace.State = .confirmed) -> FrequentPlace {
    FrequentPlace(id: EntityID(), kind: kind, name: nil, center: GeoPoint(latitude: latitude, longitude: longitude), radius: 200,
                  origin: .pinned, state: state, createdAt: .distantPast)
}

private func city(_ name: String, _ country: String, first: Double, last: Double) -> LifetimeCity {
    LifetimeCity(countryCode: country, city: name, firstAt: Date(timeIntervalSince1970: first * 3_600), lastAt: Date(timeIntervalSince1970: last * 3_600),
                 center: GeoPoint(latitude: 0, longitude: 0))
}

@Test func aTripDayWinsOverEverydayOnTheSameDay() {
    let points = [point(1, 31), point(2, 31.01), point(30, 31.02)]
    let insights = FootprintInsights.make(points: points, trips: [hours(1.5, 3)], places: [], cities: [], range: everything, timeZone: zone)
    #expect(insights.days == ["1970-01-01": .trip, "1970-01-02": .everyday])
}

@Test func timeGoesToTheEarlierPointsPlace() {
    let home = place(.home, 31)
    let points = [point(0, 31), point(8, 31.2), point(9, 31.21), point(10, 31.22)]
    let insights = FootprintInsights.make(points: points, trips: [hours(9, 11)], places: [home], cities: [], range: everything, timeZone: zone)
    #expect(insights.time[.home] == 8 * 3_600.0)
    #expect(insights.time[.elsewhere] == 3_600)
    #expect(insights.time[.trips] == 3_600)
}

@Test func aLongGapCountsAtMostTwelveHours() {
    let insights = FootprintInsights.make(points: [point(0, 31), point(40, 31)], trips: [], places: [place(.work, 31)], cities: [],
                                          range: everything, timeZone: zone)
    #expect(insights.time[.work] == 12 * 3_600.0)
}

@Test func suggestedPlacesDoNotCountAsHome() {
    let insights = FootprintInsights.make(points: [point(0, 31), point(1, 31)], trips: [], places: [place(.home, 31, state: .suggested)], cities: [],
                                          range: everything, timeZone: zone)
    #expect(insights.time[.home] == nil)
    #expect(insights.farthest == nil)
}

@Test func firstsAreCitiesFirstReachedInsideTheRangeOldestFirst() {
    let cities = [city("Nara", "JP", first: 30, last: 31), city("Kyoto", "JP", first: 26, last: 40), city("Taipei", "TW", first: 2, last: 50)]
    let insights = FootprintInsights.make(points: [], trips: [], places: [], cities: cities, range: hours(24, 48), timeZone: zone)
    #expect(insights.firsts.map(\.city) == ["Kyoto", "Nara"])
    #expect(insights.cities == 3)
    #expect(insights.countries == 2)
}

@Test func edgesComeFromThePoints() {
    let points = [point(0, 31), point(1, 35), point(2, 29), point(3, 31.5)]
    let insights = FootprintInsights.make(points: points, trips: [], places: [place(.home, 31)], cities: [], range: everything, timeZone: zone)
    #expect(insights.northernmost?.point.latitude == 35)
    #expect(insights.southernmost?.point.latitude == 29)
    #expect(insights.farthest?.point.latitude == 35)
    #expect((insights.farthest?.value ?? 0) > 400_000)
}

@Test func theLongestDayIsTheDayWithTheMostDistance() {
    let points = [point(1, 31), point(2, 31.01), point(25, 31), point(26, 31.1)]
    let insights = FootprintInsights.make(points: points, trips: [], places: [], cities: [], range: everything, timeZone: zone)
    #expect(insights.longestDay?.date == "1970-01-02")
    #expect(Int(insights.longestDay?.meters ?? 0) == Int(GeoPoint(latitude: 31, longitude: 121).meters(to: GeoPoint(latitude: 31.1, longitude: 121))))
}

@Test func pointsOutsideTheRangeAreIgnored() {
    let points = [point(1, 31), point(2, 31.01), point(30, 40)]
    let insights = FootprintInsights.make(points: points, trips: [], places: [], cities: [], range: hours(0, 24), timeZone: zone)
    #expect(insights.days.keys.sorted() == ["1970-01-01"])
    #expect(insights.northernmost?.point.latitude == 31.01)
}
