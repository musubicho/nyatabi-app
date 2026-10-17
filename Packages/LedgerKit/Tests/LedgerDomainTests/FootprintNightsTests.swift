import Foundation
import LedgerDomain
import Testing

private let zone = TimeZone(identifier: "Asia/Tokyo")!

private func night(_ day: Int, latitude: Double) -> [TrackPoint] {
    [22, 25, 28].map { hour in
        TrackPoint(at: Date(timeIntervalSince1970: Double(day * 86_400 + hour * 3_600 - 9 * 3_600)), latitude: latitude, longitude: 135, accuracy: 20, source: .coarse)
    }
}

@Test func aHomeStartsOnTheFirstOfTwoConsecutiveNights() throws {
    let points = night(3, latitude: 34.7) + night(10, latitude: 34.7) + night(11, latitude: 34.7) + night(12, latitude: 34.7)
    let place = try #require(FootprintNights.places(points, timeZone: zone).first)
    #expect(place.nights == 4)
    #expect(place.settledAt == Date(timeIntervalSince1970: Double(10 * 86_400 - 9 * 3_600)))
}

@Test func placesWithMoreNightsComeFirst() throws {
    let points = night(1, latitude: 35.0) + night(2, latitude: 35.0) + (5...9).flatMap { night($0, latitude: 34.7) }
    let places = FootprintNights.places(points, timeZone: zone)
    #expect(places.map(\.nights) == [5, 2])
    #expect(abs(try #require(places.first).center.latitude - 34.7) < 0.001)
}

@Test func theStartForAChosenSpotComesFromNightsNearIt() {
    let points = (5...9).flatMap { night($0, latitude: 34.7) }
    let near = GeoPoint(latitude: 34.7005, longitude: 135)
    #expect(FootprintNights.settledAt(near: near, radius: 150, in: FootprintNights.places(points, timeZone: zone)) == Date(timeIntervalSince1970: Double(5 * 86_400 - 9 * 3_600)))
    #expect(FootprintNights.settledAt(near: GeoPoint(latitude: 35.5, longitude: 135), radius: 150, in: FootprintNights.places(points, timeZone: zone)) == nil)
}

@Test func scatteredNightsStillGiveAFirstNight() {
    let points = night(3, latitude: 34.7) + night(20, latitude: 34.7) + night(40, latitude: 34.7)
    let places = FootprintNights.places(points, timeZone: zone)
    let near = GeoPoint(latitude: 34.7005, longitude: 135)
    #expect(FootprintNights.settledAt(near: near, radius: 150, in: places) == nil)
    #expect(FootprintNights.firstNight(near: near, radius: 150, in: places) == Date(timeIntervalSince1970: Double(3 * 86_400 - 9 * 3_600)))
    #expect(FootprintNights.firstNight(near: GeoPoint(latitude: 35.5, longitude: 135), radius: 150, in: places) == nil)
}
