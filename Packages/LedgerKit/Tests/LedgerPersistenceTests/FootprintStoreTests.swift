import Foundation
import LedgerDomain
import LedgerPersistence
import Testing

private func point(_ seconds: TimeInterval, _ source: TrackSource = .coarse) -> TrackPoint {
    TrackPoint(at: Date(timeIntervalSince1970: seconds), latitude: 35, longitude: 135, accuracy: 50, source: source)
}

@Test func pointsComeBackInTimeOrderForTheAskedIntervals() throws {
    let store = try FootprintStore.inMemory()
    try store.append([point(300), point(100, .fine), point(200, .visit), point(900)])
    let intervals = [DateInterval(start: Date(timeIntervalSince1970: 50), end: Date(timeIntervalSince1970: 250)),
                     DateInterval(start: Date(timeIntervalSince1970: 280), end: Date(timeIntervalSince1970: 400))]
    let points = try store.points(in: intervals)
    #expect(points.map(\.at.timeIntervalSince1970) == [100, 200, 300])
    #expect(points.map(\.source) == [.fine, .visit, .coarse])
}

@Test func startingASessionTwiceKeepsTheOpenOne() throws {
    let store = try FootprintStore.inMemory()
    let ledger = EntityID()
    let first = try store.startSession(ledgerId: ledger, at: Date(timeIntervalSince1970: 100))
    let again = try store.startSession(ledgerId: ledger, at: Date(timeIntervalSince1970: 200))
    #expect(again.id == first.id)
    try store.endSession(ledgerId: ledger, at: Date(timeIntervalSince1970: 300))
    #expect(try store.sessions().map(\.endsAt) == [Date(timeIntervalSince1970: 300)])
}

@Test func forgettingATripDropsItsSessionsButKeepsPoints() throws {
    let store = try FootprintStore.inMemory()
    let ledger = EntityID()
    try store.startSession(ledgerId: ledger, at: Date(timeIntervalSince1970: 100))
    try store.append([point(150)])
    try store.deleteSessions(ledgerId: ledger)
    #expect(try store.sessions().isEmpty)
    #expect(try store.points(in: [DateInterval(start: .distantPast, end: .distantFuture)]).count == 1)
    try store.clearAll()
    #expect(try store.points(in: [DateInterval(start: .distantPast, end: .distantFuture)]).isEmpty)
}

@Test func knowingWhetherAnIntervalHasPointsDoesNotLoadThem() throws {
    let store = try FootprintStore.inMemory()
    try store.append([point(100)])
    #expect(try store.hasPoints(in: [DateInterval(start: Date(timeIntervalSince1970: 50), end: Date(timeIntervalSince1970: 150))]))
    #expect(try !store.hasPoints(in: [DateInterval(start: Date(timeIntervalSince1970: 150), end: Date(timeIntervalSince1970: 250))]))
    #expect(try !store.hasPoints(in: []))
}

@Test func watchRetryDoesNotDuplicatePointsOrRepopulateClearedFootprints() throws {
    let store = try FootprintStore.inMemory()
    #expect(try store.appendWatch([point(100, .watch), point(101, .watch)], batchID: "batch-one"))
    #expect(try !store.appendWatch([point(100, .watch), point(101, .watch)], batchID: "batch-one"))
    #expect(try store.appendWatch([point(100, .watch)], batchID: "cached-fix-after-restart"))
    let interval = DateInterval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 200))
    #expect(try store.points(in: [interval]).count == 2)
    try store.clearAll()
    #expect(try !store.appendWatch([point(100, .watch)], batchID: "batch-one"))
    #expect(try store.points(in: [interval]).isEmpty)
    #expect(try store.appendWatch([point(150, .watch)], batchID: "batch-two"))
    #expect(try store.points(in: [interval]).map(\.source) == [.watch])
}

private func frequent(_ state: FrequentPlace.State = .suggested) -> FrequentPlace {
    FrequentPlace(id: EntityID(), kind: .home, name: nil, center: GeoPoint(latitude: 31.22, longitude: 121.45), radius: 120, origin: .learned, state: state,
                  createdAt: Date(timeIntervalSince1970: 1_000))
}

@Test func placesSaveUpdateAndDelete() throws {
    let store = try FootprintStore.inMemory()
    var place = frequent()
    try store.savePlace(place)
    #expect(try store.places() == [place])
    place.state = .confirmed
    place.name = "Flat"
    place.radius = 150
    try store.savePlace(place)
    #expect(try store.places() == [place])
    try store.deletePlace(id: place.id)
    #expect(try store.places().isEmpty)
}

@Test func staysComeBackSinceADateAndOldOnesArePruned() throws {
    let store = try FootprintStore.inMemory()
    let old = Stay(arrivedAt: Date(timeIntervalSince1970: 100), departedAt: Date(timeIntervalSince1970: 200), center: GeoPoint(latitude: 1, longitude: 2), accuracy: 30)
    let fresh = Stay(arrivedAt: Date(timeIntervalSince1970: 5_000), departedAt: Date(timeIntervalSince1970: 9_000), center: GeoPoint(latitude: 3, longitude: 4), accuracy: 40)
    try store.appendStay(old)
    try store.appendStay(fresh)
    #expect(try store.stays(since: Date(timeIntervalSince1970: 1_000)) == [fresh])
    try store.pruneStays(before: Date(timeIntervalSince1970: 1_000))
    #expect(try store.stays(since: .distantPast) == [fresh])
}

@Test func citiesKeepTheirFirstAndLastArrivalAndWhereTheyWereFirstSeen() throws {
    let store = try FootprintStore.inMemory()
    let kyoto = GeoPoint(latitude: 35.0116, longitude: 135.7681)
    try store.recordCity(countryCode: "JP", city: "Kyoto", at: Date(timeIntervalSince1970: 500), point: GeoPoint(latitude: 35.1, longitude: 135.9))
    try store.recordCity(countryCode: "JP", city: "Kyoto", at: Date(timeIntervalSince1970: 100), point: kyoto)
    try store.recordCity(countryCode: "JP", city: "Kyoto", at: Date(timeIntervalSince1970: 900), point: GeoPoint(latitude: 35.2, longitude: 136))
    try store.recordCity(countryCode: "CN", city: "Hangzhou", at: Date(timeIntervalSince1970: 300), point: GeoPoint(latitude: 30.27, longitude: 120.15))
    #expect(try store.cities() == [
        LifetimeCity(countryCode: "JP", city: "Kyoto", firstAt: Date(timeIntervalSince1970: 100), lastAt: Date(timeIntervalSince1970: 900), center: GeoPoint(latitude: 35.01, longitude: 135.77),
                     visits: [100.0, 500, 900].map { DateInterval(start: Date(timeIntervalSince1970: $0), end: Date(timeIntervalSince1970: $0)) }),
        LifetimeCity(countryCode: "CN", city: "Hangzhou", firstAt: Date(timeIntervalSince1970: 300), lastAt: Date(timeIntervalSince1970: 300), center: GeoPoint(latitude: 30.27, longitude: 120.15)),
    ])
}

@Test func clearingFootprintsAlsoForgetsPlacesStaysAndCities() throws {
    let store = try FootprintStore.inMemory()
    try store.savePlace(frequent(.confirmed))
    try store.appendStay(Stay(arrivedAt: Date(timeIntervalSince1970: 1), departedAt: Date(timeIntervalSince1970: 2), center: GeoPoint(latitude: 1, longitude: 2), accuracy: 30))
    try store.recordCity(countryCode: "JP", city: "Kyoto", at: Date(timeIntervalSince1970: 1), point: GeoPoint(latitude: 35, longitude: 135))
    try store.clearAll()
    #expect(try store.places().isEmpty)
    #expect(try store.stays(since: .distantPast).isEmpty)
    #expect(try store.cities().isEmpty)
}

@Test func theSameVisitDeliveredTwiceIsStoredOnce() throws {
    let store = try FootprintStore.inMemory()
    let stay = Stay(arrivedAt: Date(timeIntervalSince1970: 5_000), departedAt: Date(timeIntervalSince1970: 9_000), center: GeoPoint(latitude: 3, longitude: 4), accuracy: 40)
    try store.appendStay(stay)
    try store.appendStay(stay)
    #expect(try store.stays(since: .distantPast) == [stay])
}

@Test func statsCountPointsAndKnowTheFirstOne() throws {
    let store = try FootprintStore.inMemory()
    #expect(try store.stats() == FootprintStats(points: 0, first: nil))
    try store.append([point(300), point(100), point(200)])
    #expect(try store.stats() == FootprintStats(points: 3, first: Date(timeIntervalSince1970: 100)))
}

@Test func daysAreLocalDatesThatHavePoints() throws {
    let store = try FootprintStore.inMemory()
    try store.append([point(3_600), point(7_200), point(90_000)])
    #expect(try store.days(in: .gmt) == ["1970-01-01", "1970-01-02"])
    #expect(try store.days(in: TimeZone(secondsFromGMT: -7_200)!) == ["1969-12-31", "1970-01-01"])
}

@Test func simplifyingThinsStraightRunsInsideTheIntervalOnly() throws {
    let store = try FootprintStore.inMemory()
    let line = (0..<10).map { TrackPoint(at: Date(timeIntervalSince1970: Double($0) * 60), latitude: 35 + Double($0) * 0.001, longitude: 135, accuracy: 10, source: .fine) }
    let visit = TrackPoint(at: Date(timeIntervalSince1970: 270), latitude: 35.0045, longitude: 135, accuracy: 0, source: .visit)
    let later = (20..<23).map { TrackPoint(at: Date(timeIntervalSince1970: Double($0) * 60), latitude: 35 + Double($0) * 0.001, longitude: 135, accuracy: 10, source: .fine) }
    try store.append(line + [visit] + later)
    let removed = try store.simplify(in: DateInterval(start: .distantPast, end: Date(timeIntervalSince1970: 1_000)), tolerance: 5)
    let left = try store.points(in: [DateInterval(start: .distantPast, end: .distantFuture)])
    #expect(removed == 8)
    #expect(left.map(\.at.timeIntervalSince1970) == [0, 270, 540, 1_200, 1_260, 1_320])
}

@Test func simplifyingKeepsAPointEveryTenMinutesSoStaysKeepTheirTime() throws {
    let store = try FootprintStore.inMemory()
    let walk = (0..<5).map { TrackPoint(at: Date(timeIntervalSince1970: Double($0) * 60), latitude: 35 + Double($0) * 0.001, longitude: 135, accuracy: 10, source: .fine) }
    let stay = (1...20).map { TrackPoint(at: Date(timeIntervalSince1970: 240 + Double($0) * 540), latitude: 35.004, longitude: 135, accuracy: 10, source: .fine) }
    let leave = (1...5).map { TrackPoint(at: Date(timeIntervalSince1970: 11_040 + Double($0) * 60), latitude: 35.004 + Double($0) * 0.001, longitude: 135, accuracy: 10, source: .fine) }
    try store.append(walk + stay + leave)
    try store.simplify(in: DateInterval(start: .distantPast, end: .distantFuture), tolerance: 15)
    let times = try store.points(in: [DateInterval(start: .distantPast, end: .distantFuture)]).map(\.at.timeIntervalSince1970)
    #expect(zip(times, times.dropFirst()).allSatisfy { $1 - $0 <= 600 })
}

private func straightLine(_ count: Int) -> [TrackPoint] {
    (0..<count).map { TrackPoint(at: Date(timeIntervalSince1970: Double($0) * 10), latitude: 35 + Double($0) * 0.0001, longitude: 135, accuracy: 10, source: .fine) }
}

@Test func batchedAppendReportsProgressUpToOne() throws {
    let store = try FootprintStore.inMemory()
    var reported: [Double] = []
    let line = straightLine(12_000)
    try store.append(batches: [Array(line[..<5_000]), Array(line[5_000..<10_000]), Array(line[10_000...])]) { reported.append($0) }
    #expect(reported == [5_000.0 / 12_000, 10_000.0 / 12_000, 1])
    #expect(try store.stats().points == 12_000)
}

@Test func compressionPreviewCountsWithoutDeleting() throws {
    let store = try FootprintStore.inMemory()
    try store.append(straightLine(100))
    #expect(try store.compressionPreview(tolerance: 5) == 97)
    #expect(try store.stats().points == 100)
}

@Test func vacuumShrinksTheFileAfterCompressing() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let url = folder.appendingPathComponent("footprint.sqlite")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FootprintStore.onDisk(at: url)
    try store.append(straightLine(20_000))
    try store.vacuum()
    let before = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
    try store.simplify(in: DateInterval(start: .distantPast, end: .distantFuture), tolerance: 5)
    try store.vacuum()
    let after = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
    #expect(after < before / 4)
}
