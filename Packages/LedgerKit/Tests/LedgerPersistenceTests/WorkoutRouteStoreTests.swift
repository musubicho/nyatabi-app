import Foundation
import LedgerDomain
import LedgerPersistence
import Testing

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func route(_ id: String, from start: Double, to end: Double) -> WorkoutRoute {
    let points = stride(from: start, through: end, by: 10).map {
        TrackPoint(at: t0 + $0 * 60, latitude: 30.26, longitude: 120.16 + $0 / 1_000, accuracy: 5, source: .workout)
    }
    return WorkoutRoute(id: id, kind: .walk, start: t0 + start * 60, end: t0 + end * 60, points: points)
}

private func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

@Test func routesComeBackForTheIntervalsTheyOverlap() throws {
    let store = try WorkoutRouteStore.inMemory()
    try store.save(route("a", from: 0, to: 30))
    try store.save(route("b", from: 120, to: 150))
    let found = try store.routes(in: [DateInterval(start: t0 + 20 * 60, end: t0 + 60 * 60)])
    #expect(found.map(\.id) == ["a"])
    #expect(found.first?.points.map(\.at) == [t0 + 20 * 60, t0 + 30 * 60])
}

@Test func savingARouteAgainReplacesItsPoints() throws {
    let store = try WorkoutRouteStore.inMemory()
    try store.save(route("a", from: 0, to: 30))
    try store.save(route("a", from: 0, to: 10))
    #expect(try store.routes(in: [DateInterval(start: .distantPast, end: .distantFuture)]).first?.points.count == 2)
    try store.delete(ids: ["a"])
    #expect(try store.routes(in: [DateInterval(start: .distantPast, end: .distantFuture)]).isEmpty)
}

@Test func theWorkoutFileIsLeftOutOfBackups() throws {
    let directory = try temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let folder = directory.appendingPathComponent("Workouts", isDirectory: true)
    _ = try WorkoutRouteStore.onDisk(at: folder.appendingPathComponent("workouts.sqlite"))
    #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
}

@Test func footprintPointsIncludeAttachedWorkoutRoutes() throws {
    let footprint = try FootprintStore.inMemory()
    try footprint.append([TrackPoint(at: t0 + 15 * 60, latitude: 30.25, longitude: 120.15, accuracy: 500, source: .coarse),
                          TrackPoint(at: t0 + 90 * 60, latitude: 30.25, longitude: 120.15, accuracy: 500, source: .coarse)])
    let workouts = try WorkoutRouteStore.inMemory()
    try workouts.save(route("a", from: 0, to: 30))
    footprint.attach(workouts)
    let all = [DateInterval(start: .distantPast, end: .distantFuture)]
    #expect(try footprint.points(in: all).map(\.source) == [.workout, .workout, .workout, .workout, .coarse])
    #expect(try footprint.hasPoints(in: [DateInterval(start: t0 + 21 * 60, end: t0 + 25 * 60)]) == false)
    #expect(try footprint.hasPoints(in: [DateInterval(start: t0 + 25 * 60, end: t0 + 35 * 60)]))
}
