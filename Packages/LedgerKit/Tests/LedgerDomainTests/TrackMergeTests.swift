import Foundation
import LedgerDomain
import Testing

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func own(_ minute: Double, _ source: TrackSource = .coarse) -> TrackPoint {
    TrackPoint(at: t0 + minute * 60, latitude: 30.25, longitude: 120.15, accuracy: 500, source: source)
}

private func route(from start: Double, to end: Double) -> WorkoutRoute {
    let points = stride(from: start, through: end, by: 5).map {
        TrackPoint(at: t0 + $0 * 60, latitude: 30.26, longitude: 120.16 + $0 / 1_000, accuracy: 5, source: .workout)
    }
    return WorkoutRoute(id: "walk-1", kind: .walk, start: t0 + start * 60, end: t0 + end * 60, points: points)
}

@Test func aWorkoutRouteReplacesOwnPointsDuringTheWorkout() {
    let merged = TrackMerge.merge([own(0), own(12), own(25), own(40)], routes: [route(from: 10, to: 30)])
    #expect(merged.map(\.source) == [.coarse, .workout, .workout, .workout, .workout, .workout, .coarse])
    #expect(merged.map(\.at) == merged.map(\.at).sorted())
}

@Test func ownPointsStayWhenThereIsNoRoute() {
    let points = [own(0), own(5, .fine)]
    #expect(TrackMerge.merge(points, routes: []) == points)
}

@Test func aRouteWithoutPointsKeepsOwnPoints() {
    let empty = WorkoutRoute(id: "w", kind: .run, start: t0, end: t0 + 3_600, points: [])
    #expect(TrackMerge.merge([own(10)], routes: [empty]) == [own(10)])
}
