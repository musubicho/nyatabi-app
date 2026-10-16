import CoreGraphics
import Foundation
import LedgerDomain
import Testing

private let kyoto = GeoPoint(latitude: 35.0, longitude: 135.76)
private let tokyo = GeoPoint(latitude: 35.68, longitude: 139.76)
private let frame = CGRect(x: 36, y: 110, width: 288, height: 400)
private let canvas = CGRect(x: 0, y: 0, width: 360, height: 640)

private func walk(_ count: Int, from origin: GeoPoint = kyoto, step: Double = 0.001, segment: String? = "a", start: Date = Date(timeIntervalSince1970: 0)) -> [TrackPoint] {
    (0..<count).map { index in
        TrackPoint(at: start.addingTimeInterval(Double(index) * 60), latitude: origin.latitude, longitude: origin.longitude + Double(index) * step,
                   accuracy: 10, source: .fine, segmentID: segment)
    }
}

@Test func theFitIgnoresAFewFarAwayPoints() {
    let projection = ShareProjection(coordinates: walk(100).map(\.point) + [tokyo], frame: frame, canvas: canvas)
    #expect(projection.focus.maxX < ShareProjection.unit(tokyo).x)
    #expect(projection.point(tokyo).x > canvas.maxX)
}

@Test func aSinglePlaceStillShowsTwoKilometresAcross() {
    let projection = ShareProjection(coordinates: [kyoto], frame: frame, canvas: canvas)
    let east = GeoPoint(latitude: kyoto.latitude, longitude: kyoto.longitude + 2_000 / (111_320 * cos(kyoto.latitude * .pi / 180)))
    let width = projection.point(east).x - projection.point(kyoto).x
    #expect(abs(width - frame.width) < 2)
}

@Test func theFocusCentreLandsOnTheAnchor() {
    let anchor = CGPoint(x: 180, y: 470)
    let projection = ShareProjection(coordinates: walk(30).map(\.point), frame: frame, canvas: canvas, zoomOut: 16, anchor: anchor)
    let focus = projection.rect(projection.focus)
    #expect(abs(focus.midX - anchor.x) < 0.5 && abs(focus.midY - anchor.y) < 0.5)
}

@Test func aTinyTrailInAWideViewNeedsALoupe() {
    let points = walk(30).map(\.point)
    #expect(!ShareProjection(coordinates: points, frame: frame, canvas: canvas).needsLoupe)
    #expect(ShareProjection(coordinates: points, frame: frame, canvas: canvas, zoomOut: 64).needsLoupe)
}

@Test func linesBreakWhenTheSegmentChangesOrTheGapIsLong() {
    let first = walk(5, segment: "a")
    let second = walk(5, segment: "b", start: Date(timeIntervalSince1970: 400))
    let later = walk(5, segment: "b", start: Date(timeIntervalSince1970: 400 + LifetimeTrack.gap + 600))
    let lines = ShareTrack.lines(first + second + later, hiding: [], trimming: 0)
    #expect(lines.map(\.count) == [5, 5, 5])
}

@Test func privatePlacesAreCutOutOfTheLine() {
    let points = walk(21)
    let zone = PrivacyZone(id: EntityID(), name: "Home", center: points[10].point, radius: 150)
    let lines = ShareTrack.lines(points, hiding: [zone], trimming: 0)
    #expect(lines.count == 2)
    #expect(lines.joined().allSatisfy { !zone.contains($0.point) })
}

@Test func theEndsOfEveryLineAreTrimmed() {
    let points = walk(21)
    let lines = ShareTrack.lines(points, hiding: [], trimming: 300)
    let kept = try! #require(lines.first)
    #expect(points.first!.point.meters(to: kept.first!.point) >= 300)
    #expect(points.last!.point.meters(to: kept.last!.point) >= 300)
    #expect(ShareTrack.lines(walk(5), hiding: [], trimming: 300).isEmpty)
}

@Test func homeAndWorkBecomeOneKilometreZonesUnlessDismissed() {
    func place(_ kind: FrequentPlace.Kind, _ state: FrequentPlace.State) -> FrequentPlace {
        FrequentPlace(id: EntityID(), kind: kind, name: nil, center: kyoto, radius: 80, origin: .learned, state: state, createdAt: .distantPast)
    }
    let own = PrivacyZone(id: EntityID(), name: "Gym", center: tokyo, radius: 200)
    let places = [place(.home, .confirmed), place(.work, .confirmed), place(.home, .suggested), place(.work, .dismissed), place(.other, .confirmed)]
    let zones = ShareTrack.privateZones(places: places, zones: [own])
    #expect(zones.count == 4)
    #expect(zones.filter { $0.radius == 1_000 }.count == 3)
    #expect(zones.contains(own))
}

@Test func onlyTripDaysAreKeptWhenEverydayIsLeftOut() {
    let zone = TimeZone(identifier: "Asia/Tokyo")!
    let day = { (string: String) in LocalClock.instant(string, "12:00", zone.identifier)! }
    let points = [TrackPoint(at: day("2026-10-01"), latitude: 35, longitude: 135, accuracy: 10, source: .fine),
                  TrackPoint(at: day("2026-10-02"), latitude: 35, longitude: 135, accuracy: 10, source: .fine)]
    let kept = ShareTrack.tripDays(points, days: ["2026-10-01": .trip, "2026-10-02": .everyday], timeZone: zone)
    #expect(kept == [points[0]])
}

@Test func stampsSkipDuplicatesHiddenFarAndCrowdedPlaces() {
    let bounds = CGRect(x: 28, y: 28, width: 304, height: 500)
    let home = PrivacyZone(id: EntityID(), name: "Home", center: kyoto, radius: 1_000)
    let candidates = [
        ShareStampCandidate(name: "Kyoto", at: .distantPast, coordinate: kyoto, point: CGPoint(x: 100, y: 100)),
        ShareStampCandidate(name: "Nara", at: .distantPast, coordinate: tokyo, point: CGPoint(x: 100, y: 300)),
        ShareStampCandidate(name: "Nara", at: .distantPast, coordinate: tokyo, point: CGPoint(x: 200, y: 400)),
        ShareStampCandidate(name: "Uji", at: .distantPast, coordinate: tokyo, point: CGPoint(x: 120, y: 320)),
        ShareStampCandidate(name: "Far", at: .distantPast, coordinate: tokyo, point: CGPoint(x: 900, y: 300)),
        ShareStampCandidate(name: "Osaka", at: .distantPast, coordinate: tokyo, point: CGPoint(x: 250, y: 200)),
    ]
    let stamps = ShareStamps.place(candidates, within: bounds, hiding: [home])
    #expect(stamps.map(\.name) == ["Nara", "Osaka"])
    #expect(stamps.map(\.filled) == [false, true])
}

@Test func aZeroTrimKeepsEveryPointInFocus() {
    let projection = ShareProjection(coordinates: walk(100).map(\.point) + [tokyo], frame: frame, canvas: canvas, trim: 0)
    #expect(projection.focus.maxX >= ShareProjection.unit(tokyo).x)
}

@Test func theCityNearestHomeOrWorkIsLeftOffTheCard() {
    func city(_ name: String, _ center: GeoPoint) -> LifetimeCity {
        LifetimeCity(countryCode: "JP", city: name, firstAt: .distantPast, lastAt: .distantPast, center: center)
    }
    let home = FrequentPlace(id: EntityID(), kind: .home, name: nil, center: GeoPoint(latitude: 35.02, longitude: 135.78), radius: 80,
                             origin: .learned, state: .suggested, createdAt: .distantPast)
    let osaka = GeoPoint(latitude: 34.69, longitude: 135.5)
    let kept = ShareTrack.awayCities([city("Kyoto", kyoto), city("Osaka", osaka), city("Tokyo", tokyo)], places: [home])
    #expect(kept.map(\.city) == ["Osaka", "Tokyo"])
    let farHome = FrequentPlace(id: EntityID(), kind: .home, name: nil, center: GeoPoint(latitude: 43.06, longitude: 141.35), radius: 80,
                                origin: .learned, state: .confirmed, createdAt: .distantPast)
    #expect(ShareTrack.awayCities([city("Kyoto", kyoto)], places: [farHome]).count == 1)
}
