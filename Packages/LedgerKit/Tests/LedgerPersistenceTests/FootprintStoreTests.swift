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
