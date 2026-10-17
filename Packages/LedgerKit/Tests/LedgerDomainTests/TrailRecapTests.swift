import Foundation
import LedgerDomain
import Testing

private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = tokyo
    return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

private func point(_ date: Date, _ latitude: Double, _ longitude: Double, _ source: TrackSource = .fine) -> TrackPoint {
    TrackPoint(at: date, latitude: latitude, longitude: longitude, accuracy: 20, source: source)
}

private let station = (34.9858, 135.7588)
private let gion = (35.0037, 135.7788)

private var walkThenDinner: [TrackPoint] {
    var points = (0..<4).map { point(at(20, 10, $0 * 10), station.0 + Double($0) * 0.0001, station.1) }
    points += (1...4).map { step in
        let t = Double(step) / 5
        return point(at(20, 10, 30 + step * 5), station.0 + (gion.0 - station.0) * t, station.1 + (gion.1 - station.1) * t)
    }
    points += (0..<5).map { point(at(20, 11, $0 * 10), gion.0, gion.1 + Double($0) * 0.0001) }
    return points
}

@Test func staysAndMovesAlternate() {
    let entries = TrailRecap.entries(walkThenDinner)
    #expect(entries.count == 3)
    guard case .stay(let first) = entries[0], case .move(_, _, _, let meters) = entries[1], case .stay(let last) = entries[2] else {
        Issue.record("expected stay, move, stay: \(entries)")
        return
    }
    #expect(first.duration == 30 * 60)
    #expect(meters > 2_000 && meters < 3_500)
    #expect(abs(last.latitude - gion.0) < 0.001)
}

@Test func quietSaverStretchIsAStayNotAGap() {
    let points = [point(at(20, 9), gion.0, gion.1, .visit), point(at(20, 13), gion.0 + 0.0002, gion.1, .coarse)]
    let entries = TrailRecap.entries(points)
    #expect(entries.count == 1)
    if case .stay(let stay) = entries.first { #expect(stay.duration == 4 * 3600) } else { Issue.record("expected a stay") }
}

@Test func farSilenceBecomesAGapAndBreaksTheLine() {
    let points = [point(at(21, 13), 35.0394, 135.7292), point(at(21, 13, 5), 35.0380, 135.7300),
                  point(at(21, 16, 30), 35.0050, 135.7649), point(at(21, 16, 35), 35.0052, 135.7655)]
    #expect(TrailRecap.segments(points) == [0..<2, 2..<4])
    #expect(TrailRecap.entries(points).contains { if case .gap(at(21, 13, 5), at(21, 16, 30), _) = $0 { true } else { false } })
}

@Test func trainJumpBreaksTheLineEvenWhenQuick() {
    let points = [point(at(20, 9, 5), 35.1709, 136.8815), point(at(20, 9, 40), station.0, station.1)]
    #expect(TrailRecap.segments(points).count == 2)
}

@Test func daysFollowTheTripTimeZone() {
    let points = [point(at(20, 23, 50), gion.0, gion.1), point(at(21, 0, 10), gion.0, gion.1), point(at(21, 9), station.0, station.1)]
    let days = TrailRecap.days(points, in: tokyo)
    #expect(days.map(\.date) == ["2026-11-20", "2026-11-21"])
    #expect(days.map(\.points) == [0..<1, 1..<3])
}

@Test func gpxWritesOneTrackPerDayAndSplitsJumps() {
    var points = [point(at(20, 9, 5), 35.1709, 136.8815)] + walkThenDinner
    points.append(point(at(21, 9), station.0, station.1))
    let input = TrackExportInput(name: "Kyoto & Nara", points: points,
                                 waypoints: [TrackWaypoint(kind: .checkIn, name: "Kyoto", at: at(20, 10), latitude: station.0, longitude: station.1)],
                                 timeZone: tokyo, exportedAt: at(22, 18))
    let gpx = TrackExport.string(.gpx, input)
    #expect(gpx.components(separatedBy: "<trk>").count - 1 == 2)
    #expect(gpx.components(separatedBy: "<trkseg>").count - 1 == 3)
    #expect(gpx.components(separatedBy: "<trkpt ").count - 1 == points.count)
    #expect(gpx.contains("<name>Kyoto &amp; Nara</name>"))
    #expect(gpx.contains("<type>check-in</type>"))
}

@Test func csvHasBomHeaderAndLocalTime() {
    let input = TrackExportInput(name: "Kyoto", points: walkThenDinner, timeZone: tokyo, reducedPrecision: true)
    let lines = TrackExport.string(.csv, input).components(separatedBy: "\r\n").filter { !$0.isEmpty }
    #expect(lines.first?.hasPrefix("\u{FEFF}time_utc,local_time") == true)
    #expect(lines.count == walkThenDinner.count + 1)
    #expect(lines[1] == "2026-11-20T01:00:00Z,2026-11-20 10:00:00,Asia/Tokyo,1,1,34.986,135.759,20,fine")
}

@Test func geojsonParses() throws {
    let input = TrackExportInput(name: "Kyoto \"autumn\"", points: walkThenDinner,
                                 waypoints: [TrackWaypoint(kind: .expense, name: "Nishiki", at: at(20, 11), latitude: gion.0, longitude: gion.1)], timeZone: tokyo)
    let data = Data(TrackExport.string(.geojson, input).utf8)
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let features = try #require(object["features"] as? [[String: Any]])
    #expect(features.count == 2)
    #expect(object["name"] as? String == "Kyoto \"autumn\"")
}

@Test func fileWriteMatchesString() throws {
    let input = TrackExportInput(name: "Kyoto", points: walkThenDinner, timeZone: tokyo, exportedAt: at(22, 18))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".kml")
    defer { try? FileManager.default.removeItem(at: url) }
    try TrackExport.write(.kml, input, to: url)
    #expect(try String(contentsOf: url, encoding: .utf8) == TrackExport.string(.kml, input))
}

@Test func movedDistanceSkipsTheJumpAcrossABreak() {
    let walk = [point(at(3, 9), station.0, station.1), point(at(3, 9, 30), gion.0, gion.1)]
    let afterFlight = [point(at(3, 15), 26.2124, 127.6809), point(at(3, 15, 20), 26.2150, 127.6790)]
    let walked = TrackPoint.distance(walk)
    let landed = TrackPoint.distance(afterFlight)

    let moved = TrailRecap.movedMeters(walk + afterFlight)

    #expect(abs(moved - (walked + landed)) < 1)
    #expect(moved < TrackPoint.distance(walk + afterFlight))
}
