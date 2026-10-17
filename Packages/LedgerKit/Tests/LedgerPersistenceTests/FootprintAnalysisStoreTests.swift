import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private func sample(_ hour: Double, latitude: Double = 31) -> TrackPoint {
    TrackPoint(at: Date(timeIntervalSince1970: hour * 3_600), latitude: latitude, longitude: 121, accuracy: 10, source: .imported)
}

@Test func analysisDoesNotChangeTracksOrCityDecisionsAndCanBeRepeated() throws {
    let store = try FootprintStore.inMemory()
    let points = [sample(0), sample(0.5)]
    try store.append(points)
    try store.recordCity(countryCode: "CN", city: "Shanghai", at: points[0].at, point: points[0].point)
    let snapshot = try store.analysisSnapshot(trips: [])
    let results = try FootprintClassifier.analyze(snapshot.input)
    for _ in 0..<2 {
        let current = try store.analysisSnapshot(trips: [])
        try store.applyAnalysis(results, snapshot: current)
    }
    #expect(try store.stats().points == 2)
    #expect(try store.cities().map(\.city) == ["Shanghai"])
    #expect(try store.assessments(in: DateInterval(start: .distantPast, end: .distantFuture)).count == 2)
}

@Test func pointsRecordedAfterAPreviewDoNotInvalidateIt() throws {
    let store = try FootprintStore.inMemory()
    try store.append([sample(0), sample(0.5)])
    let snapshot = try store.analysisSnapshot(trips: [])
    let results = try FootprintClassifier.analyze(snapshot.input)
    try store.append([sample(2)])
    try store.appendStay(Stay(arrivedAt: sample(1.5).at, departedAt: sample(2.5).at, center: sample(2).point, accuracy: 10))
    try store.applyAnalysis(results, snapshot: snapshot)
    #expect(try store.analysisSnapshot(trips: []).previous == results)
}

@Test func pointsChangedInsideAPreviewInvalidateItWithoutReplacingPreviousResults() throws {
    let store = try FootprintStore.inMemory()
    try store.append([sample(0), sample(1)])
    let snapshot = try store.analysisSnapshot(trips: [])
    let results = try FootprintClassifier.analyze(snapshot.input)
    try store.applyAnalysis(results, snapshot: snapshot)
    try store.append([sample(0.5)])
    #expect(throws: FootprintStore.AnalysisError.self) {
        try store.applyAnalysis(results, snapshot: snapshot)
    }
    #expect(try store.analysisSnapshot(trips: []).previous == results)
}

@Test func oldImportsWithoutMetadataCanBeAnalyzedAndCorrected() throws {
    let store = try FootprintStore.inMemory()
    try store.append([sample(0), sample(0.5)])
    let snapshot = try store.analysisSnapshot(trips: [])
    #expect(snapshot.batchKeys.isEmpty)
    let results = try FootprintClassifier.analyze(snapshot.input)
    let range = DateInterval(start: .distantPast, end: .distantFuture)
    try store.applyAnalysis(results, snapshot: snapshot)
    let correction = FootprintCorrection(range: range, scene: .trip)
    try store.saveCorrection(correction)
    #expect(try store.assessments(in: range).allSatisfy { $0.scene == .trip })
    #expect(try store.analysisSnapshot(trips: []).input.corrections == [correction])
    try store.deleteCorrection(id: correction.id)
    #expect(try store.assessments(in: range).allSatisfy { $0.scene == .uncertain })
}

@Test func overlappingImportDatesDoNotShareBackgroundOutsideExactMembers() throws {
    let store = try FootprintStore.inMemory()
    let left = sample(0), right = sample(0, latitude: 35)
    try store.append([left, right])
    let batch = UUID()
    try store.registerImport([left], newKeys: [FootprintFix(left).key], id: batch)
    let snapshot = try store.analysisSnapshot(trips: [], batch: batch)
    try store.applyAnalysis([], snapshot: snapshot, batch: batch, context: .trip)
    let next = try store.analysisSnapshot(trips: [])
    #expect(next.input.contexts[FootprintFix(left)] == .trip)
    #expect(next.input.contexts[FootprintFix(right)] == nil)
    let repeated = UUID()
    try store.registerImport([left], newKeys: [], id: repeated)
    let duplicate = try store.analysisSnapshot(trips: [], batch: repeated)
    #expect(duplicate.batchKeys == [FootprintFix(left).key])
    #expect(duplicate.newKeys.isEmpty)
}

@Test func clearingFootprintsInvalidatesOutstandingAnalysisAndDeletesNewMetadata() throws {
    let store = try FootprintStore.inMemory()
    try store.append([sample(0), sample(0.5)])
    let snapshot = try store.analysisSnapshot(trips: [])
    let results = try FootprintClassifier.analyze(snapshot.input)
    try store.clearAll()
    #expect(throws: FootprintStore.AnalysisError.self) {
        try store.applyAnalysis(results, snapshot: snapshot)
    }
    let cleared = try store.analysisSnapshot(trips: [])
    #expect(cleared.previous.isEmpty)
    #expect(cleared.input.points.isEmpty)
    #expect(cleared.input.corrections.isEmpty)
}

@Test func aCorrectionThatConflictsWithASavedOneIsRejected() throws {
    let store = try FootprintStore.inMemory()
    let range = DateInterval(start: .distantPast, end: .distantFuture)
    try store.saveCorrection(FootprintCorrection(range: range, scene: .trip))
    #expect(throws: FootprintStore.AnalysisError.self) { try store.saveCorrection(FootprintCorrection(range: range, scene: .everyday)) }
    #expect(try store.analysisSnapshot(trips: []).input.corrections.count == 1)
}

@Test func savingACorrectionAgainReplacesIt() throws {
    let store = try FootprintStore.inMemory()
    var correction = FootprintCorrection(range: DateInterval(start: .distantPast, end: .distantFuture), scene: .trip)
    try store.saveCorrection(correction)
    correction.scene = .everyday
    try store.saveCorrection(correction)
    #expect(try store.analysisSnapshot(trips: []).input.corrections == [correction])
}

@Test func upgradingAPreClassificationDatabaseKeepsImportedPointsAndManualPlaces() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appending(path: "footprint.sqlite")
    do {
        let old = try FootprintStore.onDisk(at: url)
        try old.append([sample(0), sample(0.5)])
        try old.savePlace(FrequentPlace(id: EntityID(), kind: .home, name: "Home", center: sample(0).point, radius: 200,
                                       origin: .pinned, state: .confirmed, createdAt: .distantPast))
        try old.writer.write { db in
            let triggers = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE 'analysis_%'")
            for trigger in triggers { try db.execute(sql: "DROP TRIGGER \(trigger)") }
            try db.execute(sql: """
                DROP TABLE footprintAssessment; DROP TABLE footprintCorrection; DROP TABLE footprintImportMember;
                DROP TABLE footprintImportContext; DROP TABLE footprintAnalysisState;
                DELETE FROM grdb_migrations WHERE identifier = 'footprint-classification-v1';
                """)
        }
    }
    let upgraded = try FootprintStore.onDisk(at: url)
    #expect(try upgraded.stats().points == 2)
    #expect(try upgraded.places().first?.name == "Home")
    let snapshot = try upgraded.analysisSnapshot(trips: [])
    try upgraded.applyAnalysis(FootprintClassifier.analyze(snapshot.input), snapshot: snapshot)
    #expect(try upgraded.analysisSnapshot(trips: []).previous.count == 2)
}

@Test func disjointCorrectionsCanCoexistAndInvalidCorrectionsAreRejected() throws {
    let store = try FootprintStore.inMemory()
    let first = FootprintCorrection(range: DateInterval(start: Date(timeIntervalSince1970: 0), duration: 100), scene: .trip)
    let second = FootprintCorrection(range: DateInterval(start: Date(timeIntervalSince1970: 100), duration: 100), scene: .everyday)
    try store.saveCorrection(first)
    try store.saveCorrection(second)
    let bad = FootprintCorrection(range: first.range, center: GeoPoint(latitude: 300, longitude: 1), scene: .trip)
    #expect(throws: FootprintStore.AnalysisError.self) { try store.saveCorrection(bad) }
    #expect(try store.analysisSnapshot(trips: []).input.corrections.count == 2)
}

@Test func changingHistoricalRecordTypePreviewsAndPersistsTheSameExactMembership() throws {
    let store = try FootprintStore.inMemory()
    let points = [sample(0), sample(0.5), sample(2)]
    try store.append(points)
    let range = DateInterval(start: points[0].at, end: points[2].at)
    let keys = Set(points.prefix(2).map { FootprintFix($0).key })
    let first = try store.analysisSnapshot(trips: [])
    try store.applyAnalysis([], snapshot: first, context: .trip, historyKeys: keys)
    let trip = try store.analysisSnapshot(trips: [])
    #expect(trip.input.contexts.count == 2)
    #expect(trip.input.contexts[FootprintFix(points[2])] == nil)
    let preview = trip.input(in: range, batch: nil, context: .uncertain)
    #expect(preview.contexts.isEmpty)
    try store.applyAnalysis([], snapshot: trip, context: .uncertain, historyKeys: keys)
    #expect(try store.analysisSnapshot(trips: []).input.contexts == preview.contexts)
}
