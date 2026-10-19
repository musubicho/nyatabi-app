import Foundation
import LedgerDomain
import Testing

private let zone = TimeZone.gmt
private let everything = DateInterval(start: .distantPast, end: .distantFuture)

private func point(_ hour: Double, _ latitude: Double, _ longitude: Double = 121, source: TrackSource = .coarse, segment: String? = nil) -> TrackPoint {
    TrackPoint(at: Date(timeIntervalSince1970: hour * 3_600), latitude: latitude, longitude: longitude, accuracy: 10, source: source, segmentID: segment)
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

@Test(arguments: [TrackSource.coarse, .imported]) func aTripDayWinsOverEverydayOnTheSameDay(source: TrackSource) {
    let points = [point(1, 31, source: source), point(2, 31.01, source: source), point(30, 31.02, source: source)]
    let insights = FootprintInsights.make(points: points, trips: [hours(1.5, 3)], places: [], cities: [], range: everything, timeZone: zone)
    #expect(insights.days == ["1970-01-01": .trip, "1970-01-02": .everyday])
}

@Test(arguments: [TrackSource.coarse, .imported]) func timeGoesToTheEarlierPointsPlace(source: TrackSource) {
    let home = place(.home, 31)
    let points = [point(0, 31, source: source), point(8, 31.2, source: source), point(9, 31.21, source: source), point(10, 31.22, source: source)]
    let insights = FootprintInsights.make(points: points, trips: [hours(9, 11)], places: [home], cities: [], range: everything, timeZone: zone)
    #expect(insights.time[.home] == 8 * 3_600.0)
    #expect(insights.time[.elsewhere] == 3_600)
    #expect(insights.time[.trips] == 3_600)
}

@Test func importedHistoryHasInsightsWithoutTripsOrFrequentPlaces() throws {
    let points = try FootprintImport.parse(Data("""
    <gpx><trk><trkseg>
    <trkpt lat="31" lon="121"><time>2025-01-01T10:00:00Z</time></trkpt>
    <trkpt lat="31.01" lon="121"><time>2025-01-01T11:00:00Z</time></trkpt>
    </trkseg></trk></gpx>
    """.utf8), fileName: "history.gpx")
    let insights = FootprintInsights.make(points: points, trips: [], places: [], cities: [], range: everything, timeZone: zone)
    #expect(insights.days == ["2025-01-01": .everyday])
    #expect(insights.time[.elsewhere] == 3_600)
    #expect(insights.time[.trips] == nil)
    #expect(insights.meters > 1_000)
    #expect(insights.longestDay?.date == "2025-01-01")
}

@Test func importedTimeDoesNotBridgeSegmentsOrLongGaps() {
    let points = [point(0, 31, source: .imported, segment: "a"), point(1, 31, source: .imported, segment: "a"),
                  point(2, 32, source: .imported, segment: "b"), point(3, 32, source: .imported, segment: "b"),
                  point(40, 32, source: .imported, segment: "b"), point(41, 32, source: .imported, segment: "b")]
    let insights = FootprintInsights.make(points: points, trips: [], places: [], cities: [], range: everything, timeZone: zone)
    #expect(insights.days.count == 2)
    #expect(insights.time[.elsewhere] == 3 * 3_600.0)
    #expect(insights.meters == 0)
}

@Test(arguments: [12.0, 13.0]) func importedTimeNeedsAnIntervalOfAtMostTwelveHours(gap: Double) {
    let points = [point(0, 31, source: .imported), point(gap, 31, source: .imported)]
    let insights = FootprintInsights.make(points: points, trips: [], places: [place(.work, 31)], cities: [], range: everything, timeZone: zone)
    #expect(insights.time[.work] == (gap <= 12 ? gap * 3_600 : nil))
}

@Test func simultaneousImportedPointsDoNotCreateATimeEstimate() {
    let points = [point(1, 31, source: .imported), point(1, 31.01, source: .imported)]
    let insights = FootprintInsights.make(points: points, trips: [], places: [], cities: [], range: everything, timeZone: zone)
    #expect(insights.time.isEmpty)
    #expect(insights.days.count == 1)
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
    #expect(insights.cities == 2)
    #expect(insights.countries == 1)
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

@Test func theLongestDayRemembersWhereItsDistanceStarted() {
    let points = [point(1, 31), point(2, 31.01), point(25, 32), point(26, 32.1)]
    let insights = FootprintInsights.make(points: points, trips: [], places: [], cities: [], range: everything, timeZone: zone)
    #expect(insights.longestDay?.center == GeoPoint(latitude: 32, longitude: 121))
}

@Test func pointsOutsideTheRangeAreIgnored() {
    let points = [point(1, 31), point(2, 31.01), point(30, 40)]
    let insights = FootprintInsights.make(points: points, trips: [], places: [], cities: [], range: hours(0, 24), timeZone: zone)
    #expect(insights.days.keys.sorted() == ["1970-01-01"])
    #expect(insights.northernmost?.point.latitude == 31.01)
}

@Test func timeAtAFormerHomeAfterMovingOutIsNotHomeTime() {
    var former = place(.home, 31)
    former.periods = [hours(0, 2)]
    let points = (0...8).map { point(Double($0), 31) }
    let insights = FootprintInsights.make(points: points, trips: [], places: [former], cities: [], range: everything, timeZone: zone)
    #expect(insights.time[.home] == 2 * 3_600.0)
    #expect(insights.time[.elsewhere] == 6 * 3_600.0)
}
