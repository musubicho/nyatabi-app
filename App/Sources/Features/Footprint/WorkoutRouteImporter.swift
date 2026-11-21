import AppDiagnostics
import CoreLocation
import HealthKit
import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor
final class WorkoutRouteImporter {
    static let shared = WorkoutRouteImporter()
    nonisolated static let backfill: TimeInterval = 30 * 86_400

    private let health = HKHealthStore()
    private var started = false
    private var syncing = false
    private var store: WorkoutRouteStore?

    static var storeURL: URL {
        AppServices.dataRoot.appending(path: DeveloperMode.isSandbox ? "Sandbox/Workouts" : "Workouts").appending(path: "workouts.sqlite")
    }

    nonisolated static func kind(for type: HKWorkoutActivityType, indoor: Bool) -> WorkoutKind? {
        guard !indoor else { return nil }
        return switch type {
        case .walking: .walk
        case .running: .run
        case .hiking: .hike
        case .cycling: .cycle
        default: nil
        }
    }

    nonisolated static func since(hasAnchor: Bool, now: Date) -> Date? {
        hasAnchor ? nil : now.addingTimeInterval(-backfill)
    }

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
        attachIfEnabled()
        sync()
    }

    func setEnabled(_ enabled: Bool, askingHealth: Bool = true) async {
        let recorder = FootprintRecorder.shared
        defer { WatchFootprints.shared.settingsChanged() }
        guard enabled else {
            recorder.settings.readWorkouts = false
            recorder.store.attach(nil)
            record("footprint.workouts.clear") { try openStore()?.clearAll() }
            recorder.noteImported()
            return
        }
        guard isAvailable, BillingModel.shared.isPro else { return }
        if askingHealth {
            do {
                try await health.requestAuthorization(toShare: [], read: [HKObjectType.workoutType(), HKSeriesType.workoutRoute()])
            } catch {
                await NetworkDiagnostics.shared.record(.init("footprint.workouts.auth"), phase: "failed", error: error)
                return
            }
        }
        recorder.settings.readWorkouts = true
        attachIfEnabled()
        sync()
    }

    func sync() {
        guard FootprintRecorder.shared.settings.readWorkouts, isAvailable, !syncing, let store = openStore() else { return }
        syncing = true
        Task {
            defer { syncing = false }
            do {
                if try await Self.pull(health: health, into: store, now: Date()) { FootprintRecorder.shared.noteImported() }
            } catch {
                await NetworkDiagnostics.shared.record(.init("footprint.workouts.sync"), phase: "failed", error: error)
            }
        }
    }

    private func attachIfEnabled() {
        guard FootprintRecorder.shared.settings.readWorkouts else { return }
        FootprintRecorder.shared.store.attach(openStore())
    }

    private func openStore() -> WorkoutRouteStore? {
        if let store { return store }
        do {
            store = try WorkoutRouteStore.onDisk(at: Self.storeURL)
        } catch {
            Task { await NetworkDiagnostics.shared.record(.init("footprint.workouts.open"), phase: "failed", error: error) }
        }
        return store
    }

    private func record(_ operation: StaticString, _ body: () throws -> Void) {
        do { try body() } catch {
            Task { await NetworkDiagnostics.shared.record(.init(operation), phase: "failed", error: error) }
        }
    }

    nonisolated static let retryWindow: TimeInterval = 2 * 86_400

    nonisolated static func needsRoute(id: String, end: Date, stored: Set<String>, now: Date) -> Bool {
        !stored.contains(id) && now.timeIntervalSince(end) <= retryWindow
    }

    private nonisolated static func pull(health: HKHealthStore, into store: WorkoutRouteStore, now: Date) async throws -> Bool {
        let saved = try store.anchor()
        let anchor = saved.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
        let predicate = since(hasAnchor: anchor != nil, now: now).map { HKQuery.predicateForSamples(withStart: $0, end: nil) }
        let query = HKAnchoredObjectQueryDescriptor(predicates: [.workout(predicate)], anchor: anchor)
        let result = try await query.result(for: health)
        var changed = false
        for workout in result.addedSamples {
            let indoor = workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool ?? false
            guard let kind = kind(for: workout.workoutActivityType, indoor: indoor) else { continue }
            let points = try await locations(of: workout, health: health)
            guard !points.isEmpty else { continue }
            try store.save(WorkoutRoute(id: workout.uuid.uuidString, kind: kind, start: workout.startDate, end: workout.endDate, points: points))
            changed = true
        }
        let stored = try store.ids(since: now.addingTimeInterval(-retryWindow))
        let recent = try await HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForSamples(withStart: now.addingTimeInterval(-retryWindow), end: nil))],
                                                       sortDescriptors: []).result(for: health)
        let handled = Set(result.addedSamples.map(\.uuid.uuidString))
        for workout in recent where !handled.contains(workout.uuid.uuidString)
            && needsRoute(id: workout.uuid.uuidString, end: workout.endDate, stored: stored, now: now) {
            let indoor = workout.metadata?[HKMetadataKeyIndoorWorkout] as? Bool ?? false
            guard let kind = kind(for: workout.workoutActivityType, indoor: indoor) else { continue }
            let points = try await locations(of: workout, health: health)
            guard !points.isEmpty else { continue }
            try store.save(WorkoutRoute(id: workout.uuid.uuidString, kind: kind, start: workout.startDate, end: workout.endDate, points: points))
            changed = true
        }
        let deleted = result.deletedObjects.map(\.uuid.uuidString)
        if !deleted.isEmpty {
            try store.delete(ids: deleted)
            changed = true
        }
        try store.setAnchor(try NSKeyedArchiver.archivedData(withRootObject: result.newAnchor, requiringSecureCoding: true))
        return changed
    }

    private nonisolated static func locations(of workout: HKWorkout, health: HKHealthStore) async throws -> [TrackPoint] {
        let routes = try await HKSampleQueryDescriptor(predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))], sortDescriptors: []).result(for: health)
        var points: [TrackPoint] = []
        for route in routes {
            for try await location in HKWorkoutRouteQueryDescriptor(route).results(for: health) where location.horizontalAccuracy >= 0 {
                points.append(TrackPoint(at: location.timestamp, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                                         accuracy: location.horizontalAccuracy, source: .workout))
            }
        }
        return points.sorted { $0.at < $1.at }
    }
}
