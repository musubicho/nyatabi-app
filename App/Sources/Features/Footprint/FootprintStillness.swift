import AppDiagnostics
import CoreLocation
import CoreMotion
import LedgerDomain
import os

struct ActivitySample {
    var stationary: Bool
    var moving: Bool
    var startDate: Date

    init(stationary: Bool, moving: Bool, startDate: Date) {
        self.stationary = stationary
        self.moving = moving
        self.startDate = startDate
    }

    init(_ activity: CMMotionActivity) {
        self.init(stationary: activity.stationary, moving: activity.walking || activity.running || activity.cycling || activity.automotive, startDate: activity.startDate)
    }
}

@MainActor
final class FootprintStillness {
    private static let log = Logger(subsystem: "dev.innei.musubicho", category: "footprint")
    private static let stillFence = "still"
    private static let placeFence = "place:"
    private static let maxPlaceFences = 10

    struct Fence: Equatable {
        var center: GeoPoint
        var radius: Double
        var inside: Bool
    }

    private(set) var state: MotionState = .moving
    private(set) var lastFix: GeoPoint?
    var onChange: ((MotionState, MotionState) -> Void)?

    private var context = MotionContext(everyday: false, pauseWhenStill: true, liveSharing: false, places: [])
    private var active = false
    private var lastAccuracy: Double = 0
    private let activity = CMMotionActivityManager()
    private var watchingActivity = false
    private var stillSince: Date?
    private var stillTimer: Timer?
    private var monitor: CLMonitor?
    private var fences: [String: Fence] = [:]

    var isPaused: Bool { state != .moving }

    func start() {
        Task {
            let monitor = await CLMonitor("footprint")
            for identifier in await monitor.identifiers { await monitor.remove(identifier) }
            self.monitor = monitor
            syncFences()
            do {
                for try await event in await monitor.events where event.state == .unsatisfied {
                    fenceExited(event.identifier)
                }
            } catch {
                Self.log.error("fence events ended: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
                Task { await NetworkDiagnostics.shared.record(.init("footprint.fence"), phase: "failed", error: error) }
            }
        }
    }

    func update(active: Bool, context: MotionContext, foreground: Bool) {
        let changed = active != self.active || context != self.context
        self.context = context
        self.active = active
        if !active {
            state = .moving
        } else if changed {
            if let lastFix { handle(.fix(lastFix, accuracy: lastAccuracy)) } else if context.liveSharing { handle(.movingDetected) }
        }
        watchActivity(active && context.pauseWhenStill && !context.liveSharing, foreground: foreground)
        syncFences()
    }

    func fix(_ point: GeoPoint, accuracy: Double) {
        lastFix = point
        lastAccuracy = accuracy
        guard active else { return }
        handle(.fix(point, accuracy: accuracy))
        if state == .moving, let stillSince, Date().timeIntervalSince(stillSince) >= FootprintMotion.stillAfter {
            handle(.stationary(for: Date().timeIntervalSince(stillSince), at: point))
        }
    }

    func handle(_ event: MotionEvent) {
        guard active else { return }
        switch event {
        case .visitArrived(let point), .paused(let point), .stationary(_, let point):
            lastFix = point
            lastAccuracy = 0
        default:
            break
        }
        let next = FootprintMotion.next(state, event, context)
        guard next != state else { return }
        let previous = state
        state = next
        Self.log.info("motion \(String(describing: previous), privacy: .public) → \(String(describing: next), privacy: .public)")
        if next == .moving, event != .movingDetected { confirmMovement() }
        syncFences()
        onChange?(previous, next)
    }

    func observe(_ sample: ActivitySample) {
        if sample.stationary {
            stillSince = stillSince ?? sample.startDate
            scheduleStillCheck()
        } else if sample.moving {
            forgetStillness()
            handle(.movingDetected)
        }
    }

    func wantedFences() -> [String: Fence] {
        guard active else { return [:] }
        var wanted: [String: Fence] = [:]
        if context.everyday {
            let confirmed = context.places.filter { $0.state == .confirmed }
            let nearest = lastFix.map { fix in confirmed.sorted { $0.center.meters(to: fix) < $1.center.meters(to: fix) } } ?? confirmed
            for place in nearest.prefix(Self.maxPlaceFences) {
                wanted[Self.placeFence + place.id.description] = Fence(center: place.center, radius: place.radius, inside: state == .atPlace(place.id))
            }
        }
        if case .still(let anchor) = state { wanted[Self.stillFence] = Fence(center: anchor, radius: FootprintMotion.stillFenceRadius, inside: true) }
        return wanted
    }

    private func fenceExited(_ identifier: String) {
        switch state {
        case .still where identifier == Self.stillFence: handle(.fenceExited)
        case .atPlace(let id) where identifier == Self.placeFence + id.description: handle(.fenceExited)
        default: break
        }
    }

    // A fence exit, a far fix or a visit departure can be noise while the phone lies still; only real movement in the last minutes clears the still time.
    private func confirmMovement() {
        guard watchingActivity else { return }
        let now = Date()
        activity.queryActivityStarting(from: now.addingTimeInterval(-5 * 60), to: now, to: .main) { [weak self] activities, _ in
            let moved = (activities ?? []).contains { $0.confidence != .low && ActivitySample($0).moving }
            MainActor.assumeIsolated { if moved { self?.forgetStillness() } }
        }
    }

    private func forgetStillness() {
        stillSince = nil
        stillTimer?.invalidate()
    }

    // A suspended app gets no activity callbacks and cannot show the prompt, so a first-time request waits for the foreground.
    private func watchActivity(_ wanted: Bool, foreground: Bool) {
        let status = CMMotionActivityManager.authorizationStatus()
        let allowed = status == .authorized || (status == .notDetermined && foreground)
        let watch = wanted && allowed && CMMotionActivityManager.isActivityAvailable()
        guard watch != watchingActivity else { return }
        watchingActivity = watch
        guard watch else {
            activity.stopActivityUpdates()
            forgetStillness()
            return
        }
        activity.startActivityUpdates(to: .main) { [weak self] activity in
            guard let activity, activity.confidence != .low else { return }
            MainActor.assumeIsolated { self?.observe(ActivitySample(activity)) }
        }
    }

    private func scheduleStillCheck() {
        stillTimer?.invalidate()
        guard let stillSince, state == .moving else { return }
        let wait = max(0, stillSince.addingTimeInterval(FootprintMotion.stillAfter).timeIntervalSinceNow) + 1
        stillTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkStill() }
        }
    }

    private func checkStill() {
        guard let stillSince, let lastFix else { return }
        handle(.stationary(for: Date().timeIntervalSince(stillSince), at: lastFix))
    }

    private func syncFences() {
        guard let monitor else { return }
        let wanted = wantedFences()
        let stale = fences.filter { wanted[$0.key] != $0.value }.map(\.key)
        let added = wanted.filter { fences[$0.key] != $0.value }
        guard !stale.isEmpty || !added.isEmpty else { return }
        fences = wanted
        Task {
            for identifier in stale { await monitor.remove(identifier) }
            for (identifier, fence) in added {
                let center = CLLocationCoordinate2D(latitude: fence.center.latitude, longitude: fence.center.longitude)
                await monitor.add(CLMonitor.CircularGeographicCondition(center: center, radius: fence.radius), identifier: identifier,
                                  assuming: fence.inside ? .satisfied : .unsatisfied)
            }
        }
    }
}
