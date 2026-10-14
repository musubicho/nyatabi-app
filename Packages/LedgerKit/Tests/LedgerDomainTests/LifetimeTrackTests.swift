import Foundation
import LedgerDomain
import Testing

private func point(_ hour: Double, _ latitude: Double, _ longitude: Double = 121) -> TrackPoint {
    TrackPoint(at: Date(timeIntervalSince1970: hour * 3_600), latitude: latitude, longitude: longitude, accuracy: 10, source: .coarse)
}

@Test func segmentsSplitWhereATripStartsOrEnds() {
    let trip = DateInterval(start: Date(timeIntervalSince1970: 2 * 3_600), end: Date(timeIntervalSince1970: 4 * 3_600))
    let segments = LifetimeTrack.segments([point(0, 31), point(1, 31.1), point(2, 31.2), point(3, 31.3), point(4, 31.4), point(5, 31.5)], trips: [trip])
    #expect(segments.map(\.trip) == [false, true, false])
    #expect(segments.map(\.points.count) == [2, 2, 2])
}

@Test func aLongGapStartsANewSegment() {
    let segments = LifetimeTrack.segments([point(0, 31), point(1, 31.1), point(9, 35), point(10, 35.1)], trips: [])
    #expect(segments.map(\.points.count) == [2, 2])
}

@Test func simplifyingDropsPointsOnAStraightLineAndKeepsCorners() {
    let line = [GeoPoint(latitude: 31, longitude: 121), GeoPoint(latitude: 31.001, longitude: 121), GeoPoint(latitude: 31.002, longitude: 121),
                GeoPoint(latitude: 31.002, longitude: 121.002)]
    #expect(LifetimeTrack.simplify(line, tolerance: 5) == [line[0], line[2], line[3]])
    #expect(LifetimeTrack.simplify(Array(line.prefix(2)), tolerance: 5) == Array(line.prefix(2)))
}

@Test func simplifyingToABudgetKeepsEverySegmentsEnds() {
    let wiggle = (0..<2_000).map { GeoPoint(latitude: 31 + Double($0) * 0.0001, longitude: 121 + ($0.isMultiple(of: 2) ? 0 : 0.00002)) }
    let segments = [TrackSegment(trip: false, points: wiggle), TrackSegment(trip: true, points: wiggle.reversed())]
    let simplified = LifetimeTrack.simplify(segments, budget: 200)
    #expect(simplified.map(\.points.count).reduce(0, +) <= 200)
    #expect(simplified.map(\.trip) == [false, true])
    #expect(simplified[0].points.first == wiggle.first && simplified[0].points.last == wiggle.last)
}

@Test func lifetimeDistanceSkipsTheJumpsBetweenSegments() {
    let segments = LifetimeTrack.segments([point(0, 31), point(1, 31.01), point(30, 35), point(31, 35.01)], trips: [])
    #expect(abs(LifetimeTrack.distance(segments) - 2_224) < 5)
}
