import ActivityKit
import CoreLocation
import Foundation
import LedgerDomain
import UIKit

@MainActor final class TripActivityController {
    static let shared = TripActivityController()

    private var input: TripActivityInput?
    private var facts = TransitFacts()
    private var timer: Timer?
    private var started = false
    private var loaded = false
    private var pending: Task<Void, Never>?

    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        center.addObserver(forName: TripActivitySettings.changed, object: nil, queue: .main) { _ in
            Task { @MainActor in TripActivityController.shared.refresh() }
        }
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.significantTimeChangeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in WidgetSnapshotWriter.shared.refresh() }
            }
        }
    }

    func apply(_ input: TripActivityInput?) {
        self.input = input
        loaded = true
        refresh()
    }

    func record(_ facts: TransitFacts) {
        guard facts != self.facts else { return }
        self.facts = facts
        refresh()
    }

    func refresh() {
        guard loaded else { return }
        let now = Date()
        let context = TripActivitySync.Context(
            input: input, facts: facts,
            enabled: TripActivitySettings.showsDuringTrips && ActivityAuthorizationInfo().areActivitiesEnabled,
            forgetRequests: !TripActivitySettings.showsDuringTrips,
            canSchedule: CLLocationManager().authorizationStatus == .authorizedAlways,
            foreground: UIApplication.shared.applicationState != .background,
            showsSpend: TripActivitySettings.showsSpend, showsAmounts: WidgetStore.showsLockAmounts,
            reminder: TripActivitySettings.departureReminder ? TimeInterval(TripActivitySettings.reminderMinutes * 60) : nil,
            outingMeters: FootprintRecorder.shared.outing.map { _ in TrackPoint.distance(FootprintRecorder.shared.outingTrack()) })
        let previous = pending
        pending = Task.detached {
            await previous?.value
            await TripActivitySync.run(context, now: now)
        }
        guard context.enabled, let input, let stops = current(input, now: now) else {
            TransitTracker.shared.watch(nil)
            timer?.invalidate()
            return
        }
        TransitTracker.shared.watch(watch(input, stops: stops, now: now))
        arm(input, lead: context.reminder, now: now)
    }

    private func current(_ input: TripActivityInput, now: Date) -> [TripStop]? {
        if let carry = TripActivityPlanner.day(input.carry), carry.end > now { return input.carry }
        return TripActivityPlanner.day(input.stops) == nil ? nil : input.stops
    }

    private func watch(_ input: TripActivityInput, stops: [TripStop], now: Date) -> TransitTracker.Watch {
        let moment = TripActivityPlanner.moment(stops, at: now, facts: facts)
        let upcoming = moment.phase == .upcoming
        let ride = upcoming ? (moment.plan?.kind.isTransport == true ? moment.plan : nil) : moment.plan
        return TransitTracker.Watch(ride: ride, next: upcoming ? moment.plan : moment.later, lodging: input.lodging)
    }

    private func arm(_ input: TripActivityInput, lead: TimeInterval?, now: Date) {
        timer?.invalidate()
        let days = [input.carry, input.stops].compactMap(TripActivityPlanner.day)
        let stops = input.carry + input.stops
        let moment = TripActivityPlanner.moment(current(input, now: now) ?? [], at: now, facts: facts)
        let reminders = lead.map { lead in stops.filter(\.kind.isTransport).map { $0.start.addingTimeInterval(-lead) } } ?? []
        let marks = [moment.staleDate] + days.map(\.end) + reminders + days.flatMap(\.segments).map(\.start) + stops.map(\.start)
        guard let next = marks.compactMap(\.self).filter({ $0 > now }).min() else { return }
        timer = Timer.scheduledTimer(withTimeInterval: next.timeIntervalSince(now) + 1, repeats: false) { _ in
            Task { @MainActor in TripActivityController.shared.refresh() }
        }
    }
}
