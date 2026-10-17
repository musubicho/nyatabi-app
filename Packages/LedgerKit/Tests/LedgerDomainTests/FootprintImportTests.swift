import Foundation
import LedgerDomain
import Testing

private func parse(_ text: String, _ name: String = "Timeline.json") throws -> [TrackPoint] {
    try FootprintImport.parse(Data(text.utf8), fileName: name)
}

private func seconds(_ text: String) -> TimeInterval {
    ISO8601DateFormatter().date(from: text)!.timeIntervalSince1970
}

@Test func readsTheGooglePhoneExport() throws {
    let points = try parse("""
    {"semanticSegments":[
      {"startTime":"2024-04-03T08:00:00.000+02:00","endTime":"2024-04-03T10:00:00.000+02:00",
       "timelinePath":[{"point":"50.0506312°, 14.3439906°","time":"2024-04-03T08:14:00.000+02:00"}]},
      {"startTime":"2024-04-03T10:00:00.000+02:00","endTime":"2024-04-03T12:00:00.000+02:00",
       "visit":{"topCandidate":{"placeLocation":{"latLng":"50.1°, 14.4°"}}}},
      {"startTime":"2024-04-03T12:00:00.000+02:00","endTime":"2024-04-03T12:30:00.000+02:00",
       "activity":{"start":{"latLng":"50.1°, 14.4°"},"end":{"latLng":"50.2°, 14.5°"}}}],
     "rawSignals":[{"position":{"LatLng":"48.833657°, 2.256223°","accuracyMeters":13,"timestamp":"2024-04-03T07:44:37.000+02:00"}}],
     "userLocationProfile":{}}
    """)
    #expect(points.map(\.at.timeIntervalSince1970) == [
        seconds("2024-04-03T05:44:37Z"), seconds("2024-04-03T06:14:00Z"), seconds("2024-04-03T08:00:00Z"), seconds("2024-04-03T10:00:00Z"),
        seconds("2024-04-03T10:30:00Z"),
    ])
    #expect(points.first?.latitude == 48.833657)
    #expect(points.first?.accuracy == 13)
    #expect(points[1].longitude == 14.3439906)
    #expect(points.last?.latitude == 50.2)
    #expect(points.allSatisfy { $0.source == .imported })
}

@Test func readsTheGoogleIOSExport() throws {
    let points = try parse("""
    [{"startTime":"2024-05-01T09:00:00.000+08:00","endTime":"2024-05-01T11:00:00.000+08:00",
      "timelinePath":[{"point":"geo:31.2,121.4","durationMinutesOffsetFromStartTime":"30"}]},
     {"startTime":"2024-05-01T11:00:00.000+08:00","endTime":"2024-05-01T12:00:00.000+08:00",
      "visit":{"topCandidate":{"placeLocation":"geo:31.25,121.45"}}},
     {"startTime":"2024-05-01T12:00:00.000+08:00","endTime":"2024-05-01T12:20:00.000+08:00",
      "activity":{"start":"geo:31.25,121.45","end":"geo:31.3,121.5"}}]
    """, "location-history.json")
    #expect(points.map(\.at.timeIntervalSince1970) == [
        seconds("2024-05-01T01:30:00Z"), seconds("2024-05-01T03:00:00Z"), seconds("2024-05-01T04:00:00Z"), seconds("2024-05-01T04:20:00Z"),
    ])
    #expect(points.first?.latitude == 31.2)
    #expect(points.last?.longitude == 121.5)
}

@Test func readsRecordsJSON() throws {
    let points = try parse("""
    {"locations":[{"latitudeE7":533690550,"longitudeE7":836950010,"accuracy":22,"timestamp":"2024-06-15T14:21:29.460Z"},
                  {"latitudeE7":533690000,"longitudeE7":836950000,"timestampMs":"1718460000000"}]}
    """, "Records.json")
    #expect(points.count == 2)
    #expect(points.first?.at.timeIntervalSince1970 == 1_718_460_000)
    #expect(points.last?.latitude == 53.369055)
    #expect(points.last?.accuracy == 22)
}

@Test func readsSemanticLocationHistory() throws {
    let points = try parse("""
    {"timelineObjects":[
      {"activitySegment":{"startLocation":{"latitudeE7":533407440,"longitudeE7":837026901},"endLocation":{"latitudeE7":533519706,"longitudeE7":837596359},
       "duration":{"startTimestamp":"2024-03-15T07:05:14.222Z","endTimestamp":"2024-03-15T07:11:13.214Z"}}},
      {"placeVisit":{"location":{"latitudeE7":533690550,"longitudeE7":836950010},
       "duration":{"startTimestampMs":"1710486673214","endTimestampMs":"1710491117226"}}}]}
    """, "2024_MARCH.json")
    #expect(points.count == 4)
    #expect(points.first?.latitude == 53.340744)
    #expect(points.last?.longitude == 83.695001)
}

@Test func readsGPXTrackPoints() throws {
    let points = try parse("""
    <?xml version="1.0"?><gpx version="1.1"><trk><trkseg>
    <trkpt lat="35.0" lon="135.7"><time>2025-03-12T01:00:00Z</time></trkpt>
    <trkpt lat="35.01" lon="135.71"><ele>40</ele><time>2025-03-12T01:05:00Z</time></trkpt>
    <trkpt lat="35.02" lon="135.72"></trkpt>
    </trkseg></trk></gpx>
    """, "walk.gpx")
    #expect(points.map(\.latitude) == [35.0, 35.01])
    #expect(points.last?.at.timeIntervalSince1970 == seconds("2025-03-12T01:05:00Z"))
}

@Test func readsGeoJSONWithCoordinateTimes() throws {
    let points = try parse("""
    {"type":"FeatureCollection","features":[{"type":"Feature","properties":{"coordTimes":[["2025-03-12T01:00:00Z","2025-03-12T01:05:00Z"]]},
     "geometry":{"type":"MultiLineString","coordinates":[[[135.7,35.0],[135.71,35.01]]]}},
     {"type":"Feature","properties":{},"geometry":{"type":"Point","coordinates":[135.8,35.1]}}]}
    """, "trip.geojson")
    #expect(points.map(\.longitude) == [135.7, 135.71])
}

@Test func anUnknownFileIsRejected() {
    #expect(throws: FootprintImport.Failure.unrecognized(.unknownFormat)) { try parse("{\"hello\":1}") }
    #expect(throws: FootprintImport.Failure.unrecognized(.unreadable)) { try parse("not json") }
}

@Test func differentFixesAtTheSameTimestampArePreserved() throws {
    let points = try parse("""
    {"locations":[{"latitudeE7":10,"longitudeE7":10,"timestampMs":"2000"},{"latitudeE7":20,"longitudeE7":20,"timestampMs":"1000"},
                  {"latitudeE7":30,"longitudeE7":30,"timestampMs":"2000"}]}
    """)
    #expect(points.map(\.at.timeIntervalSince1970) == [1, 2, 2])
}

@Test func planningMergesMissingFixesOnAnExistingDay() {
    let points = [0.0, 1, 25, 26, 50].map { TrackPoint(at: Date(timeIntervalSince1970: $0 * 3_600), latitude: 0, longitude: 0, accuracy: 10, source: .imported) }
    let plan = FootprintImport.plan(points, existingPoints: [points[2]], timeZone: .gmt)
    #expect(plan.points.map(\.at.timeIntervalSince1970) == [0, 3_600, 93_600, 180_000])
    #expect(plan.days == 3)
    #expect(plan.addedPoints == 4)
    #expect(plan.skippedPoints == 1)
}

@Test func savingBatchesNeverSplitALocalDay() {
    let hours = (0..<72).map { TrackPoint(at: Date(timeIntervalSince1970: Double($0) * 3_600), latitude: 35, longitude: 135, accuracy: 10, source: .imported) }
    let plan = FootprintImport.plan(hours, existingPoints: [], timeZone: .gmt)
    let batches = plan.batches(atLeast: 30, timeZone: .gmt)
    #expect(batches.map(\.count) == [48, 24])
    #expect(batches.flatMap(\.self) == hours)
}

@Test func separateGPXSegmentsAreNotJoinedAcrossAShortGap() throws {
    let points = try parse("""
    <gpx><trk><trkseg><trkpt lat="35" lon="135"><time>2025-01-01T01:00:00Z</time></trkpt></trkseg>
    <trkseg><trkpt lat="36" lon="136"><time>2025-01-01T01:05:00Z</time></trkpt></trkseg></trk></gpx>
    """, "segments.gpx")
    #expect(LifetimeTrack.segments(points, trips: []).count == 2)
    #expect(LifetimeTrack.distance(LifetimeTrack.segments(points, trips: [])) == 0)
    #expect(TrailRecap.segments(points).count == 2)
}

@Test func readingAGPXReportsProgressThroughTheFile() throws {
    let rows = (0..<500).map { "<trkpt lat=\"31\" lon=\"121.\(1000 + $0)\"><time>2026-01-01T00:\(String(format: "%02d", $0 / 60)):\(String(format: "%02d", $0 % 60))Z</time></trkpt>" }
    let text = "<gpx><trk><trkseg>\n" + rows.joined(separator: "\n") + "\n</trkseg></trk></gpx>"
    let reported = Reported()
    let points = try FootprintImport.parse(Data(text.utf8), fileName: "walk.gpx") { reported.append($0) }
    #expect(points.count == 500)
    #expect(reported.values.count > 2)
    #expect(reported.values == reported.values.sorted())
    #expect(reported.values.last == 1)
}

private final class Reported: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []
    var values: [Double] { lock.withLock { stored } }
    func append(_ value: Double) { lock.withLock { stored.append(value) } }
}
