import Foundation
import LedgerDomain

extension FootprintRecorder {
    var outing: ManualSession? {
        FootprintPlan.activeOuting(sessions: sessions, pro: BillingModel.shared.isPro, now: Date())
    }

    func startOuting() {
        outingLeftHome = false
        attempt("footprint.session") { try store.startOuting(at: Date()) }
        reloadSessions()
    }

    func stopOuting() {
        let now = Date()
        for session in sessions where session.isOuting && session.endsAt == nil {
            attempt("footprint.session") { try store.endOuting(id: session.id, at: now) }
        }
        reloadSessions()
    }

    func outingTrack() -> [TrackPoint] {
        _ = revision
        guard let outing else { return [] }
        return (try? store.points(in: [DateInterval(start: outing.startsAt, end: max(Date(), outing.startsAt))])) ?? []
    }

    var outingAccess: OutingLocationAccess {
        switch authorization {
        case .authorizedAlways, .authorizedWhenInUse: .recordable
        case .notDetermined: .undetermined
        default: .blocked
        }
    }

    func outingFix(_ point: GeoPoint, accuracy: Double) {
        guard let outing else { return }
        let now = Date()
        OutingActivityController.shared.sync(outing: outing, inTrip: !windows.isEmpty, now: now)
        if FootprintPlan.hasLeftHome(point, accuracy: accuracy, places: places, now: now) { outingLeftHome = true }
        guard FootprintPlan.outingShouldStop(outing, at: point, leftHome: outingLeftHome, places: places, inTrip: !windows.isEmpty, now: now) else { return }
        stopOuting()
    }
}
