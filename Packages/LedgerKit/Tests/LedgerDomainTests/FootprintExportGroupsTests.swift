import Foundation
import LedgerDomain
import Testing

private func point(_ day: Double) -> TrackPoint {
    TrackPoint(at: Date(timeIntervalSince1970: day * 86_400), latitude: 31, longitude: 121, accuracy: 10, source: .coarse)
}

private func days(_ start: Double, _ end: Double) -> DateInterval {
    DateInterval(start: Date(timeIntervalSince1970: start * 86_400), end: Date(timeIntervalSince1970: end * 86_400))
}

@Test func oneFileKeepsEveryPoint() {
    let groups = FootprintExportGroups.make([point(1), point(2)], split: .one, trips: [], timeZone: .gmt, name: "Footprints", everyday: "Everyday")
    #expect(groups.map(\.name) == ["Footprints"])
    #expect(groups.first?.points.count == 2)
}

@Test func perTripPutsDaysOutsideTripsInEveryday() {
    let points = [point(1), point(5.5), point(6), point(10.5), point(20)]
    let trips = [FootprintExportGroups.Trip(interval: days(5, 7), name: "Kyoto"), FootprintExportGroups.Trip(interval: days(10, 11), name: "Kyoto"),
                 FootprintExportGroups.Trip(interval: days(30, 31), name: "Empty")]
    let groups = FootprintExportGroups.make(points, split: .trip, trips: trips, timeZone: .gmt, name: "Footprints", everyday: "Everyday")
    #expect(groups.map(\.name) == ["Kyoto", "Kyoto 2", "Everyday"])
    #expect(groups.map(\.points.count) == [2, 1, 2])
}

@Test func perMonthNamesFilesByLocalMonth() {
    let groups = FootprintExportGroups.make([point(1), point(40), point(41)], split: .month, trips: [], timeZone: .gmt, name: "Footprints", everyday: "Everyday")
    #expect(groups.map(\.name) == ["Footprints 1970-01", "Footprints 1970-02"])
    #expect(groups.map(\.points.count) == [1, 2])
}
