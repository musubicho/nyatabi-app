import Foundation
import LedgerDomain
import Testing

private func point(_ minute: Double, _ latitude: Double) -> TrackPoint {
    TrackPoint(at: Date(timeIntervalSince1970: minute * 60), latitude: latitude, longitude: 121, accuracy: 10, source: .fine)
}

private let home = PrivacyZone(id: EntityID(), name: "Home", center: GeoPoint(latitude: 31, longitude: 121), radius: 300)

@Test func pointsInsideAZoneAreDroppedAndTheTrackBreaksThere() {
    let points = [point(0, 30.99), point(1, 30.995), point(2, 31), point(3, 31.001), point(4, 31.005), point(5, 31.01)]
    let masked = PrivacyZone.mask(points, waypoints: [], zones: [home])
    #expect(masked.points.map(\.latitude) == [30.99, 30.995, 31.005, 31.01])
    #expect(masked.breaks == [2])
}

@Test func aTrackStartingInsideAZoneDoesNotBreakAtItsFirstPoint() {
    let masked = PrivacyZone.mask([point(0, 31), point(1, 31.01), point(2, 31.02)], waypoints: [], zones: [home])
    #expect(masked.points.count == 2)
    #expect(masked.breaks.isEmpty)
}

@Test func waypointsInsideAZoneAreDropped() {
    let waypoints = [TrackWaypoint(kind: .checkIn, name: "Home", at: .distantPast, latitude: 31, longitude: 121),
                     TrackWaypoint(kind: .checkIn, name: "Away", at: .distantPast, latitude: 32, longitude: 121)]
    #expect(PrivacyZone.mask([], waypoints: waypoints, zones: [home]).waypoints.map(\.name) == ["Away"])
}

@Test func noZonesKeepsEverything() {
    let points = [point(0, 31), point(1, 31.01)]
    let masked = PrivacyZone.mask(points, waypoints: [], zones: [])
    #expect(masked.points == points)
    #expect(masked.breaks.isEmpty)
}

@Test func exportsStartANewSegmentAtEachBreak() {
    let points = [point(0, 30.99), point(1, 30.995), point(2, 31), point(4, 31.005), point(5, 31.01)]
    let masked = PrivacyZone.mask(points, waypoints: [], zones: [home])
    let input = TrackExportInput(name: "Walk", points: masked.points, timeZone: .gmt, breaks: masked.breaks)
    #expect(TrackExport.string(.gpx, input).components(separatedBy: "<trkseg>").count - 1 == 2)
    #expect(TrackExport.string(.kml, input).components(separatedBy: "<LineString>").count - 1 == 2)
    #expect(TrackExport.string(.csv, input).contains(",2,31.005000,"))
}

@Test func historyCutoffs() {
    let now = Date(timeIntervalSince1970: 400 * 86_400)
    #expect(TrackHistory.never.cutoff(now: now) == nil)
    #expect(TrackHistory.year.cutoff(now: now) == Date(timeIntervalSince1970: 35 * 86_400))
    #expect(TrackHistory.quarter.cutoff(now: now) == Date(timeIntervalSince1970: 310 * 86_400))
}

@Test func settingsKeepZonesAndHistoryThroughCoding() throws {
    var settings = FootprintSettings()
    #expect(settings.privacyZones.isEmpty)
    #expect(settings.simplifyAfter == .never)
    settings.privacyZones = [home]
    settings.simplifyAfter = .year
    let decoded = try JSONDecoder().decode(FootprintSettings.self, from: JSONEncoder().encode(settings))
    #expect(decoded == settings)
}
