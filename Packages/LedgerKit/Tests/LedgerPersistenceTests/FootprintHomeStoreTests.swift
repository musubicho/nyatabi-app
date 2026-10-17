import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private let center = GeoPoint(latitude: 31, longitude: 121)

private func date(_ day: Int) -> Date { Date(timeIntervalSince1970: Double(day * 86_400)) }

private func home(periods: [DateInterval], createdAt: Date = date(0)) -> FrequentPlace {
    FrequentPlace(id: EntityID(), kind: .home, name: nil, center: center, radius: 150, origin: .pinned, state: .confirmed, createdAt: createdAt, periods: periods)
}

private func reopenBeforeHomes(_ url: URL, setUp: (FootprintStore) throws -> Void) throws -> FootprintStore {
    do {
        let old = try FootprintStore.onDisk(at: url)
        try setUp(old)
        try old.writer.write { db in
            try db.execute(sql: "DROP TABLE homePeriod; DELETE FROM grdb_migrations WHERE identifier = 'footprint-home-periods'")
        }
    }
    return try FootprintStore.onDisk(at: url)
}

@Test func upgradingMovesResidenceCorrectionsIntoHomesAndKeepsOtherCorrections() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "footprint.sqlite")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let lived = DateInterval(start: date(10), end: date(200))
    let residence = FootprintCorrection(range: lived, center: center, radius: 200, role: .residence)
    let trip = FootprintCorrection(range: DateInterval(start: date(50), end: date(55)), scene: .trip)
    let store = try reopenBeforeHomes(url) { old in
        try old.writer.write { db in
            for correction in [residence, trip] {
                try db.execute(sql: "INSERT INTO footprintCorrection VALUES (?, ?)", arguments: [correction.id.uuidString, try JSONEncoder().encode(correction)])
            }
        }
    }
    let homes = try store.places().filter { $0.kind == .home }
    #expect(homes.count == 1)
    #expect(homes.first?.state == .confirmed)
    #expect(homes.first?.radius == 200)
    #expect(homes.first?.periods == [lived])
    let snapshot = try store.analysisSnapshot(trips: [])
    #expect(snapshot.input.corrections == [trip])
    #expect(snapshot.input.homes == [FootprintHome(center: center, radius: 200, period: lived)])
}

@Test func upgradingGivesAConfirmedHomeAnOpenPeriodFromWhenItWasSaved() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "footprint.sqlite")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let store = try reopenBeforeHomes(url) { old in
        try old.writer.write { db in
            try db.execute(sql: "INSERT INTO place (kind, name, latitude, longitude, radius, origin, state, createdAt) VALUES ('home', NULL, 31, 121, 150, 'learned', 'confirmed', ?)",
                           arguments: [date(30).timeIntervalSince1970])
            try db.execute(sql: "INSERT INTO place (kind, name, latitude, longitude, radius, origin, state, createdAt) VALUES ('home', NULL, 35, 139, 150, 'learned', 'suggested', ?)",
                           arguments: [date(30).timeIntervalSince1970])
        }
    }
    let homes = try store.places().filter { $0.kind == .home }
    #expect(homes.first { $0.state == .confirmed }?.periods == [DateInterval(start: date(30), end: .distantFuture)])
    #expect(homes.first { $0.state == .suggested }?.periods == [])
}

@Test func savedHomePeriodsFeedAnalysisAndInvalidateAnOlderPreview() throws {
    let store = try FootprintStore.inMemory()
    try store.append([TrackPoint(at: date(100), latitude: 31, longitude: 121, accuracy: 10, source: .imported)])
    let before = try store.analysisSnapshot(trips: [])
    var place = home(periods: [DateInterval(start: date(10), end: date(20))])
    try store.savePlace(place)
    place.periods = [DateInterval(start: date(10), end: date(20)), DateInterval(start: date(90), end: .distantFuture)]
    try store.savePlace(place)
    #expect(try store.places().first?.periods == place.periods)
    #expect(try store.analysisSnapshot(trips: []).input.homes.map(\.period) == place.periods)
    #expect(throws: FootprintStore.AnalysisError.self) { try store.applyAnalysis([], snapshot: before) }
}

@Test func deletingAHomeDeletesItsPeriods() throws {
    let store = try FootprintStore.inMemory()
    let place = home(periods: [DateInterval(start: date(10), end: date(20))])
    try store.savePlace(place)
    try store.deletePlace(id: try #require(store.places().first?.id))
    #expect(try store.analysisSnapshot(trips: []).input.homes.isEmpty)
    #expect(try store.writer.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM homePeriod") } == 0)
}

@Test func clearingFootprintsRemovesHomePeriods() throws {
    let store = try FootprintStore.inMemory()
    try store.savePlace(home(periods: [DateInterval(start: date(10), end: date(20))]))
    try store.clearAll()
    #expect(try store.writer.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM homePeriod") } == 0)
}

@Test func nightSamplesKeepOnePointPerHalfHour() throws {
    let store = try FootprintStore.inMemory()
    try store.append((0..<120).map { TrackPoint(at: Date(timeIntervalSince1970: Double($0 * 60)), latitude: 31, longitude: 121, accuracy: 10, source: .coarse) })
    #expect(try store.sparsePoints().count == 4)
}

private func insert(_ corrections: [FootprintCorrection], into db: Database) throws {
    for correction in corrections {
        try db.execute(sql: "INSERT INTO footprintCorrection VALUES (?, ?)", arguments: [correction.id.uuidString, try JSONEncoder().encode(correction)])
    }
}

@Test func upgradingSortsDaysInsideNewHomePeriodsAgain() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "footprint.sqlite")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let points = [5, 20, 100, 250].map { TrackPoint(at: date($0), latitude: 31, longitude: 121, accuracy: 10, source: .imported) }
    let residence = FootprintCorrection(range: DateInterval(start: date(10), end: date(200)), center: center, radius: 200, role: .residence)
    let store = try reopenBeforeHomes(url) { old in
        try old.append(points)
        let snapshot = try old.analysisSnapshot(trips: [])
        try old.applyAnalysis(try FootprintClassifier.analyze(snapshot.input), snapshot: snapshot)
        try old.writer.write { try insert([residence], into: $0) }
    }
    #expect(try store.unclassifiedRange() == DateInterval(start: date(20), end: date(100)))
}

@Test func upgradingKeepsTheSceneOfAResidenceCorrectionThatWasNotEveryday() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "footprint.sqlite")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let range = DateInterval(start: date(10), end: date(40))
    let residence = FootprintCorrection(range: range, center: center, radius: 200, scene: .trip, role: .residence)
    let store = try reopenBeforeHomes(url) { old in try old.writer.write { try insert([residence], into: $0) } }
    let kept = try #require(try store.corrections().first)
    #expect(try store.corrections().count == 1)
    #expect(kept.range == range && kept.center == center && kept.radius == 200 && kept.scene == .trip && kept.role == nil)
    #expect(try store.places().filter { $0.kind == .home }.count == 1)
}

@Test func upgradingMergesResidenceCorrectionsAtOnePlaceIntoOneHome() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "footprint.sqlite")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let first = DateInterval(start: date(10), end: date(50)), second = DateInterval(start: date(100), end: date(150))
    let nearby = GeoPoint(latitude: 31.0005, longitude: 121)
    let store = try reopenBeforeHomes(url) { old in
        try old.writer.write { db in
            try db.execute(sql: "INSERT INTO place (kind, name, latitude, longitude, radius, origin, state, createdAt) VALUES ('home', NULL, 31, 121, 150, 'learned', 'confirmed', ?)",
                           arguments: [date(300).timeIntervalSince1970])
            try insert([FootprintCorrection(range: second, center: nearby, radius: 200, role: .residence),
                        FootprintCorrection(range: first, center: center, radius: 200, role: .residence)], into: db)
        }
    }
    let homes = try store.places().filter { $0.kind == .home }
    #expect(homes.count == 1)
    #expect(homes.first?.periods == [first, second, DateInterval(start: date(300), end: .distantFuture)])
}
