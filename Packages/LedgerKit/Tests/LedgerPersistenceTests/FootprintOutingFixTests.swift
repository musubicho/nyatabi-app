import Foundation
import LedgerDomain
import LedgerPersistence
import Testing

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

@Test func startingAfterTheCapClosesTheForgottenOutingAtItsCap() throws {
    let store = try FootprintStore.inMemory()
    let forgotten = try store.startOuting(at: t0)
    let fresh = try store.startOuting(at: t0 + FootprintPlan.outingCap + 600)
    #expect(fresh.id != forgotten.id)
    #expect(fresh.startsAt == t0 + FootprintPlan.outingCap + 600)
    let sessions = try store.sessions()
    #expect(sessions.first { $0.id == forgotten.id }?.endsAt == t0 + FootprintPlan.outingCap)
    #expect(sessions.first { $0.id == fresh.id }?.endsAt == nil)
}

@Test func clearingFootprintsAlsoClearsWorkoutRoutesButKeepsTheirAnchor() throws {
    let store = try FootprintStore.inMemory()
    let workouts = try WorkoutRouteStore.inMemory()
    let points = [TrackPoint(at: t0, latitude: 30.26, longitude: 120.16, accuracy: 5, source: .workout),
                  TrackPoint(at: t0 + 60, latitude: 30.261, longitude: 120.16, accuracy: 5, source: .workout)]
    try workouts.save(WorkoutRoute(id: "w", kind: .walk, start: t0, end: t0 + 60, points: points))
    try workouts.setAnchor(Data([7]))
    store.attach(workouts)
    try store.clearAll()
    let all = DateInterval(start: .distantPast, end: .distantFuture)
    #expect(try store.points(in: [all]).isEmpty)
    #expect(try workouts.routes(in: [all]).isEmpty)
    #expect(try workouts.anchor() == Data([7]))
}

@Test func storedWorkoutIDsAreListedFromADate() throws {
    let workouts = try WorkoutRouteStore.inMemory()
    let point = TrackPoint(at: t0, latitude: 30.26, longitude: 120.16, accuracy: 5, source: .workout)
    try workouts.save(WorkoutRoute(id: "old", kind: .walk, start: t0 - 86_400 * 3, end: t0 - 86_400 * 3 + 60, points: [point]))
    try workouts.save(WorkoutRoute(id: "new", kind: .run, start: t0, end: t0 + 60, points: [point]))
    #expect(try workouts.ids(since: t0 - 86_400) == ["new"])
}

@Test func aWatchRecordingThatSyncedRecentlyIsStillRunning() throws {
    let store = try FootprintStore.inMemory()
    let points = [TrackPoint(at: t0, latitude: 30.26, longitude: 120.16, accuracy: 5, source: .watch),
                  TrackPoint(at: t0 + 1_200, latitude: 30.27, longitude: 120.16, accuracy: 5, source: .watch)]
    try store.appendWatchRecording(points, batchID: "b1", recordingID: "r1", ledgerID: nil, startedAt: t0)
    #expect(try store.runningWatchRecording(now: t0 + 1_500) == t0)
    #expect(try store.runningWatchRecording(now: t0 + 1_200 + 16 * 60) == nil)
    #expect(try store.runningWatchRecording(now: t0 + FootprintPlan.outingCap + 1) == nil)
}
