import ActivityKit
import AppDiagnostics
import Foundation
import LedgerDomain

@MainActor
final class OutingActivityController {
    static let shared = OutingActivityController()
    private static let updateEvery: TimeInterval = 20
    private typealias Outing = Activity<OutingActivityAttributes>

    private var updatedAt = Date.distantPast
    private var hadOuting = false

    static func refreshesTrip(had: Bool, has: Bool, inTrip: Bool) -> Bool {
        inTrip && had != has
    }

    func sync(outing: ManualSession?, inTrip: Bool, now: Date = Date()) {
        let changed = Self.refreshesTrip(had: hadOuting, has: outing != nil, inTrip: inTrip)
        hadOuting = outing != nil
        guard let outing, !inTrip else {
            Self.end(keeping: nil)
            if changed || (inTrip && outing != nil && now.timeIntervalSince(updatedAt) >= Self.updateEvery) {
                updatedAt = now
                TripActivityController.shared.refresh()
            }
            return
        }
        let currentID = Outing.activities.first { $0.attributes.startedAt == outing.startsAt }?.id
        Self.end(keeping: currentID)
        guard currentID == nil || now.timeIntervalSince(updatedAt) >= Self.updateEvery else { return }
        updatedAt = now
        let track = FootprintRecorder.shared.outingTrack()
        let state = OutingActivityAttributes.ContentState(meters: TrackPoint.distance(track),
                                                          shape: OutingShape.sample(track.map { ($0.latitude, $0.longitude) }, limit: 40))
        let stopsAt = outing.startsAt.addingTimeInterval(FootprintPlan.outingCap)
        let content = ActivityContent(state: state, staleDate: stopsAt)
        if let currentID {
            Task.detached { await Outing.activities.first { $0.id == currentID }?.update(content) }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            _ = try Outing.request(attributes: OutingActivityAttributes(startedAt: outing.startsAt, stopsAt: stopsAt), content: content)
        } catch {
            Task { await NetworkDiagnostics.shared.record(.init("footprint.outing.activity"), phase: "failed", error: error) }
        }
    }

    private static func end(keeping id: String?) {
        let stale = Outing.activities.map(\.id).filter { $0 != id }
        guard !stale.isEmpty else { return }
        Task.detached {
            for activity in Outing.activities where stale.contains(activity.id) { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
