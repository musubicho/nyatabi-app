import AppDiagnostics
import CoreLocation
import Foundation
import LedgerDomain
import os

struct TransitFence: Hashable, Sendable {
    enum Role: String, Sendable { case origin, destination, next, lodging }

    var role: Role
    var plan: EntityID?

    static func identifier(_ role: Role, _ plan: EntityID?) -> String { "\(role.rawValue):\(plan?.description ?? "")" }

    static func parse(_ identifier: String) -> TransitFence? {
        let parts = identifier.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let role = Role(rawValue: String(parts[0])) else { return nil }
        if parts[1].isEmpty { return TransitFence(role: role, plan: nil) }
        guard let plan = EntityID(String(parts[1])) else { return nil }
        return TransitFence(role: role, plan: plan)
    }
}

@MainActor final class TransitTracker: NSObject, CLLocationManagerDelegate {
    struct Watch: Hashable {
        var ride: TripStop?
        var next: TripStop?
        var lodging: TripPoint?
    }

    static let shared = TransitTracker()
    nonisolated private static let log = Logger(subsystem: "dev.innei.musubicho", category: "liveActivity")
    static let boardingSpeed: Double = 7
    static let movingSpeed: Double = 3
    static let arrivalRadius: Double = 500

    private let manager = CLLocationManager()
    private var monitorTask: Task<CLMonitor, Never>?
    private var fenceQueue: Task<Void, Never>?
    private var watching = Watch()
    private var fences: [String: TripPoint]?
    private var facts = TransitFacts()
    private var day = ""
    private var session: CLBackgroundActivitySession?
    private var updating = false

    override private init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 100
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    func start() {
        _ = monitor()
        syncFences()
    }

    func watch(_ watch: Watch?) {
        let watch = watch ?? Watch()
        rollDay()
        if watch.ride?.id != watching.ride?.id {
            facts.atOrigin = nil
            facts.boarded = false
            facts.moving = false
            facts.remainingMeters = nil
            facts.speed = nil
        }
        watching = watch
        syncFences()
        syncUpdates()
    }

    private func rollDay() {
        let today = LocalClock.string(Date(), in: .current)
        guard today != day else { return }
        day = today
        facts = TransitFacts()
    }

    private var always: Bool { manager.authorizationStatus == .authorizedAlways }

    private func wantedFences() -> [String: (TripPoint, Double)] {
        guard always else { return [:] }
        var wanted: [String: (TripPoint, Double)] = [:]
        if let ride = watching.ride, ride.kind != .flight, let origin = ride.origin {
            wanted[TransitFence.identifier(.origin, ride.id)] = (origin, 300)
        }
        if let ride = watching.ride, let destination = ride.destination {
            wanted[TransitFence.identifier(.destination, ride.id)] = (destination, ride.kind == .flight ? 3_000 : Self.arrivalRadius)
        }
        if let next = watching.next, !next.kind.isTransport, let place = next.destination {
            wanted[TransitFence.identifier(.next, next.id)] = (place, 150)
        }
        if let lodging = watching.lodging { wanted[TransitFence.identifier(.lodging, nil)] = (lodging, 150) }
        return wanted
    }

    private func syncFences() {
        let wanted = wantedFences()
        let points = wanted.mapValues(\.0)
        guard points != fences else { return }
        let applied = fences ?? [:]
        fences = points
        let previous = fenceQueue
        let monitor = monitor()
        fenceQueue = Task { @MainActor in
            await previous?.value
            let monitor = await monitor.value
            let existing = Set(await monitor.identifiers)
            for identifier in existing where wanted[identifier] == nil || applied[identifier] != points[identifier] {
                await monitor.remove(identifier)
            }
            for (identifier, fence) in wanted where !existing.contains(identifier) || applied[identifier] != fence.0 {
                await monitor.add(CLMonitor.CircularGeographicCondition(center: fence.0.coordinate, radius: fence.1), identifier: identifier,
                                  assuming: .unsatisfied)
            }
        }
    }

    private func monitor() -> Task<CLMonitor, Never> {
        if let monitorTask { return monitorTask }
        let task = Task { @MainActor in
            let monitor = await CLMonitor("liveActivity")
            Task { @MainActor in
                do {
                    for try await event in await monitor.events { TransitTracker.shared.fence(event.identifier, state: event.state) }
                } catch {
                    Self.log.error("fence events ended: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
                    Task { await NetworkDiagnostics.shared.record(.init("liveActivity.fence"), phase: "failed", error: error) }
                }
            }
            return monitor
        }
        monitorTask = task
        return task
    }

    private func fence(_ identifier: String, state: CLMonitor.Event.State) {
        guard state == .satisfied || state == .unsatisfied, let fence = TransitFence.parse(identifier) else { return }
        rollDay()
        let inside = state == .satisfied
        switch fence.role {
        case .origin:
            guard fence.plan == watching.ride?.id else { return }
            facts.atOrigin = inside
            if !inside { facts.boarded = true }
        case .destination, .next:
            guard inside, let plan = fence.plan else { return }
            facts.arrived.insert(plan)
        case .lodging:
            facts.atLodging = inside
        }
        syncUpdates()
        TripActivityController.shared.record(facts)
    }

    private func syncUpdates() {
        let now = Date()
        let riding = watching.ride.map { ride in
            let end = (ride.end ?? ride.start.addingTimeInterval(TripActivityPlanner.openRideCap)).addingTimeInterval(TripActivityPlanner.delayCap)
            return ride.kind != .flight && ride.start <= now && now < end && !facts.arrived.contains(ride.id)
        } ?? false
        let wanted = TripActivitySettings.liveDistance && riding && (always || manager.authorizationStatus == .authorizedWhenInUse)
        guard wanted != updating else { return }
        updating = wanted
        if wanted {
            if session == nil, !always { session = CLBackgroundActivitySession() }
            manager.allowsBackgroundLocationUpdates = true
            manager.startUpdatingLocation()
        } else {
            manager.stopUpdatingLocation()
            session?.invalidate()
            session = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in TransitTracker.shared.fix(location) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Self.log.error("location failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
    }

    private func fix(_ location: CLLocation) {
        guard let ride = watching.ride, location.horizontalAccuracy >= 0, location.horizontalAccuracy < 200 else { return }
        let speed = location.speed >= 0 ? location.speed : nil
        facts.speed = speed
        facts.moving = (speed ?? 0) > Self.movingSpeed
        if (speed ?? 0) > Self.boardingSpeed { facts.boarded = true }
        if let destination = ride.destination {
            let remaining = location.distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
            facts.remainingMeters = remaining
            if remaining < Self.arrivalRadius { facts.arrived.insert(ride.id) }
        }
        syncUpdates()
        TripActivityController.shared.record(facts)
    }
}

extension TripPoint {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}
