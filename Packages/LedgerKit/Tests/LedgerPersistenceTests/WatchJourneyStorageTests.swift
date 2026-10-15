import Foundation
import LedgerDomain
import LedgerPersistence
import Testing

private func watchPoint(_ at: Double) -> TrackPoint {
    TrackPoint(at: Date(timeIntervalSince1970: at), latitude: 35, longitude: 135, accuracy: 10, source: .watch)
}

@Test func independentWatchRecordingBackfillsItsTripAndRetriesWithoutDuplicates() throws {
    let store = try FootprintStore.inMemory()
    let trip = EntityID()
    let start = Date(timeIntervalSince1970: 100)
    #expect(try store.appendWatchRecording([watchPoint(120), watchPoint(160)], batchID: "first", recordingID: "recording", ledgerID: trip, startedAt: start))
    #expect(try !store.appendWatchRecording([watchPoint(120)], batchID: "first", recordingID: "recording", ledgerID: trip, startedAt: start))
    #expect(try store.appendWatchRecording([watchPoint(140), watchPoint(160)], batchID: "delayed", recordingID: "recording", ledgerID: trip, startedAt: start))
    let intervals = try store.watchIntervals(ledgerID: trip)
    #expect(try store.points(in: intervals).map(\.at.timeIntervalSince1970) == [120, 140, 160])
    #expect(try store.sessions().isEmpty)
}

@Test func watchCheckInsSurviveRetryAndClearingPreventsLateOfflineDataFromReappearing() throws {
    let store = try FootprintStore.inMemory()
    let trip = EntityID()
    #expect(try store.appendWatchCheckIn(id: "garden", ledgerID: trip, name: "Garden", point: watchPoint(120)))
    #expect(try !store.appendWatchCheckIn(id: "garden", ledgerID: trip, name: "Garden", point: watchPoint(120)))
    #expect(try store.watchCheckIns(ledgerID: trip).map(\.name) == ["Garden"])
    try store.clearAll(at: Date(timeIntervalSince1970: 200))
    #expect(try !store.appendWatchCheckIn(id: "offline-old", ledgerID: trip, name: "Old", point: watchPoint(150)))
    #expect(try store.appendWatchRecording([watchPoint(150), watchPoint(220)], batchID: "offline-batch", recordingID: "walk", ledgerID: trip,
                                         startedAt: Date(timeIntervalSince1970: 100)))
    #expect(try store.watchCheckIns().isEmpty)
    #expect(try store.points(in: [DateInterval(start: .distantPast, end: .distantFuture)]).map(\.at.timeIntervalSince1970) == [220])
    #expect(try store.appendWatchCheckIn(id: "new", ledgerID: trip, name: "New", point: watchPoint(240)))
    #expect(try store.watchCheckIns(ledgerID: trip).map(\.name) == ["New"])
}
