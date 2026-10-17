import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Testing

private func sample(_ hour: Double) -> TrackPoint {
    TrackPoint(at: Date(timeIntervalSince1970: hour * 3_600), latitude: 31, longitude: 121, accuracy: 10, source: .imported)
}

@Test func unclassifiedPointsAreFoundAfterAnApply() throws {
    let store = try FootprintStore.inMemory()
    try store.append([sample(0), sample(1)])
    #expect(try store.unclassifiedRange() == DateInterval(start: sample(0).at, end: sample(1).at))
    let snapshot = try store.analysisSnapshot(trips: [])
    try store.applyAnalysis(try FootprintClassifier.analyze(snapshot.input), snapshot: snapshot)
    #expect(try store.unclassifiedRange() == nil)
    try store.append([sample(5), sample(6)])
    #expect(try store.unclassifiedRange() == DateInterval(start: sample(5).at, end: sample(6).at))
}

@Test func aSnapshotForARangeLoadsOnlyThatRange() throws {
    let store = try FootprintStore.inMemory()
    try store.append([sample(0), sample(10), sample(20)])
    let snapshot = try store.analysisSnapshot(trips: [], range: DateInterval(start: sample(5).at, end: sample(15).at))
    #expect(snapshot.input.points.map(\.at) == [sample(10).at])
}

@Test func aRangeSnapshotStaysValidWhenLaterPointsArrive() throws {
    let store = try FootprintStore.inMemory()
    try store.append([sample(0), sample(10), sample(20)])
    let snapshot = try store.analysisSnapshot(trips: [], range: DateInterval(start: sample(5).at, end: sample(15).at))
    try store.append([sample(30)])
    try store.applyAnalysis(try FootprintClassifier.analyze(snapshot.input), snapshot: snapshot)
    try store.append([sample(7)])
    #expect(throws: FootprintStore.AnalysisError.self) { try store.applyAnalysis([], snapshot: snapshot) }
}

@Test func resultsFromOlderRulesAreCounted() throws {
    let store = try FootprintStore.inMemory()
    try store.append([sample(0), sample(1)])
    let snapshot = try store.analysisSnapshot(trips: [])
    try store.applyAnalysis(try FootprintClassifier.analyze(snapshot.input), snapshot: snapshot)
    #expect(try store.outdatedAssessmentCount() == 0)
    try store.writer.write { try $0.execute(sql: "UPDATE footprintAssessment SET version = version - 1") }
    #expect(try store.outdatedAssessmentCount() == 2)
}

@Test func savedCorrectionsCanBeListed() throws {
    let store = try FootprintStore.inMemory()
    let correction = FootprintCorrection(range: DateInterval(start: sample(0).at, end: sample(5).at), scene: .trip)
    try store.saveCorrection(correction)
    #expect(try store.corrections() == [correction])
}

@Test func registeringAnImportReportsProgress() throws {
    let store = try FootprintStore.inMemory()
    let points = (0..<10).map { sample(Double($0)) }
    try store.append(points)
    var reported: [Double] = []
    try store.registerImport(points, newKeys: Set(points.map { FootprintFix($0).key }), id: UUID()) { reported.append($0) }
    #expect(reported.last == 1)
    #expect(reported == reported.sorted())
}

@Test func anImportCanBeMarkedAsATrip() throws {
    let store = try FootprintStore.inMemory()
    let points = [sample(0), sample(1)]
    try store.append(points)
    let batch = UUID()
    try store.registerImport(points, newKeys: Set(points.map { FootprintFix($0).key }), id: batch)
    try store.setImportContext(batch, .trip)
    let input = try store.analysisSnapshot(trips: []).input
    #expect(points.allSatisfy { input.contexts[FootprintFix($0)] == .trip })
}
