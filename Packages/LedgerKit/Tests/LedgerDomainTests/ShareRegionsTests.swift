import Foundation
import LedgerDomain
import Testing

private let utc = TimeZone(identifier: "UTC")!

private func square(_ minLon: Double, _ minLat: Double, _ size: Double) -> [GeoPoint] {
    [GeoPoint(latitude: minLat, longitude: minLon), GeoPoint(latitude: minLat, longitude: minLon + size),
     GeoPoint(latitude: minLat + size, longitude: minLon + size), GeoPoint(latitude: minLat + size, longitude: minLon)]
}

private func visit(_ latitude: Double, _ longitude: Double, day: Int) -> TrackPoint {
    TrackPoint(at: Date(timeIntervalSince1970: Double(day) * 86_400 + 3_600), latitude: latitude, longitude: longitude, accuracy: 10, source: .fine)
}

private let east = ShareRegion(id: "A", names: ["en": "East"], rings: [square(0, 0, 1)])
private let west = ShareRegion(id: "B", names: ["en": "West"], rings: [square(2, 0, 1)])

@Test func aWeekInARegionFillsItFullyAndAShortVisitLightly() {
    let points = (0..<8).map { visit(0.5, 0.5, day: $0) } + (0..<2).map { visit(0.5, 2.5, day: $0) } + [visit(5, 5, day: 1)]
    let levels = ShareRegions.levels([east, west], points: points, timeZone: utc)
    #expect(levels == ["A": .week, "B": .visited])
}

@Test func manyPointsOnTheSameDayCountOnce() {
    let points = (0..<50).map { visit(0.5, 0.5 + Double($0) * 0.001, day: 3) }
    #expect(ShareRegions.levels([east], points: points, timeZone: utc) == ["A": .visited])
}

@Test func aPointInAHoleIsOutsideTheRegion() {
    let ring = ShareRegion(id: "R", names: [:], rings: [square(0, 0, 3), square(1, 1, 1)])
    #expect(ShareRegions.region(containing: GeoPoint(latitude: 0.5, longitude: 0.5), in: [ring])?.id == "R")
    #expect(ShareRegions.region(containing: GeoPoint(latitude: 1.5, longitude: 1.5), in: [ring]) == nil)
}

@Test func theNameFallsBackToEnglish() {
    let region = ShareRegion(id: "K", names: ["en": "Kyoto", "ja": "京都府"], rings: [])
    #expect(region.name(for: "ja") == "京都府")
    #expect(region.name(for: "zh-Hans") == "Kyoto")
}
