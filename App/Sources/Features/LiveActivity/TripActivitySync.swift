import ActivityKit
import AppDiagnostics
import Foundation
import LedgerDomain
import os

enum TripActivitySync {
    struct Context: Sendable {
        var input: TripActivityInput?
        var facts: TransitFacts
        var enabled: Bool
        var forgetRequests: Bool
        var canSchedule: Bool
        var foreground: Bool
        var showsSpend: Bool
        var showsAmounts: Bool
        var reminder: TimeInterval?
        var outingMeters: Double? = nil

        var spend: TripActivityAttributes.Spend {
            guard let input else { return .hidden }
            return TripActivitySource.spend(input.spend, count: input.count, showsSpend: showsSpend, showsAmounts: showsAmounts)
        }
    }

    private static let log = Logger(subsystem: "dev.innei.musubicho", category: "liveActivity")
    private static let silence = AlertConfiguration.AlertSound.named("LiveActivitySilence.caf")
    private static let closeAfter: TimeInterval = 10 * 60

    private struct Owner {
        var day: TripActivityDay?
        var stops: [TripStop]
        var index: Int
    }

    private struct Days {
        var carry: TripActivityDay?
        var today: TripActivityDay?
        var tomorrow: TripActivityDay?

        init(_ input: TripActivityInput) {
            carry = TripActivityPlanner.day(input.carry)
            today = TripActivityPlanner.day(input.stops)
            tomorrow = TripActivityPlanner.day(input.tomorrow)
        }

        func owner(of segment: DateInterval, _ input: TripActivityInput) -> Owner {
            if let carry, carry.segments.contains(segment) || (today.map { segment.end <= $0.start } ?? true) {
                return Owner(day: carry, stops: input.carry, index: input.day - 1)
            }
            if let tomorrow, tomorrow.segments.contains(segment) || segment.start >= (today?.end ?? .distantFuture) {
                return Owner(day: tomorrow, stops: input.tomorrow, index: input.day + 1)
            }
            return Owner(day: today, stops: input.stops, index: input.day)
        }
    }

    static func run(_ context: Context, now: Date) async {
        let activities = Activity<TripActivityAttributes>.activities.filter { $0.activityState == .active || $0.activityState == .pending }
        guard context.enabled, let input = context.input else {
            for activity in activities { await dismiss(activity) }
            if context.forgetRequests { TripActivityLog.forgetRequests() }
            return
        }
        let days = Days(input)
        guard days.carry != nil || days.today != nil else {
            for activity in activities { await dismiss(activity) }
            return
        }
        var alive: [Activity<TripActivityAttributes>] = []
        for activity in activities {
            if activity.attributes.ledgerId == input.ledgerId { alive.append(activity) } else { await dismiss(activity) }
        }
        let open = { (day: TripActivityDay?) in day.flatMap { TripActivityLog.closed($0) ? nil : $0 } }
        let plan = TripActivitySchedule.reconcile(today: TripActivitySchedule.segments(carry: open(days.carry), today: open(days.today), now: now),
                                                  tomorrow: days.tomorrow?.segments.first, existing: alive.map(\.segment), now: now,
                                                  canSchedule: context.canSchedule, foreground: context.foreground)
        for activity in alive where plan.end.contains(activity.segment) {
            let owner = days.owner(of: activity.segment, input)
            let finishes = owner.day.map { TripActivitySchedule.finishesDay(activity.segment, dayEnd: $0.end, now: now) } ?? false
            await close(activity, context: context, owner: owner, finishesDay: finishes, now: now)
        }
        if context.foreground {
            if let segment = plan.startNow, !TripActivityLog.requested(segment) {
                request(segment, context: context, owner: days.owner(of: segment, input), now: now)
            }
            for segment in plan.schedule where !TripActivityLog.requested(segment) {
                schedule(segment, context: context, owner: days.owner(of: segment, input))
            }
        }
        for activity in alive where !plan.end.contains(activity.segment) && activity.activityState == .active {
            await update(activity, context: context, owner: days.owner(of: activity.segment, input), now: now)
        }
    }

    private static func content(_ owner: Owner, context: Context, dayCount: Int, at date: Date, live: Bool)
        -> (state: TripActivityAttributes.ContentState, moment: TripActivityMoment) {
        let moment = TripActivityPlanner.moment(owner.stops, at: date, facts: live ? context.facts : TransitFacts())
        return (TripActivitySource.state(moment, day: owner.index, dayCount: dayCount, spend: live ? context.spend : .hidden, outingMeters: context.outingMeters), moment)
    }

    private static func attributes(_ segment: DateInterval, _ input: TripActivityInput) -> TripActivityAttributes {
        TripActivityAttributes(ledgerId: input.ledgerId, segmentStart: segment.start, segmentEnd: segment.end)
    }

    private static func request(_ segment: DateInterval, context: Context, owner: Owner, now: Date) {
        guard let input = context.input else { return }
        let (state, moment) = content(owner, context: context, dayCount: input.dayCount, at: now, live: true)
        do {
            _ = try Activity.request(attributes: attributes(segment, input), content: ActivityContent(state: state, staleDate: moment.staleDate),
                                     pushType: nil)
            TripActivityLog.markRequested(segment)
        } catch {
            report(error, "liveActivity.request")
        }
    }

    private static func schedule(_ segment: DateInterval, context: Context, owner: Owner) {
        guard let input = context.input else { return }
        let (state, moment) = content(owner, context: context, dayCount: input.dayCount, at: segment.start, live: false)
        let title = moment.plan?.title ?? String(localized: "Today's trip")
        let body = moment.plan.map { String(localized: "Up next · \($0.start.formatted(date: .omitted, time: .shortened))") } ?? ""
        do {
            _ = try Activity.request(attributes: attributes(segment, input), content: ActivityContent(state: state, staleDate: moment.staleDate),
                                     pushType: nil, style: .standard, alertConfiguration: alert(title, body), start: segment.start)
            TripActivityLog.markRequested(segment)
        } catch {
            report(error, "liveActivity.schedule")
        }
    }

    private static func update(_ activity: Activity<TripActivityAttributes>, context: Context, owner: Owner, now: Date) async {
        guard let input = context.input else { return }
        let (state, moment) = content(owner, context: context, dayCount: input.dayCount, at: now, live: true)
        if moment.phase == .dayDone, context.facts.atLodging, let day = owner.day, activity.segment.end == day.end {
            TripActivityLog.close(day)
            await close(activity, context: context, owner: owner, finishesDay: true, now: now)
            return
        }
        if let lead = context.reminder, let stop = TripActivitySchedule.departureReminder(owner.stops, at: now, lead: lead),
           !TripActivityLog.reminded(stop.id) {
            TripActivityLog.markReminded(stop.id)
            let body = String(localized: "Departs at \(stop.start.formatted(date: .omitted, time: .shortened))")
            await activity.update(ActivityContent(state: state, staleDate: moment.staleDate), alertConfiguration: alert(stop.title, body))
            return
        }
        guard state != activity.content.state || moment.staleDate != activity.content.staleDate else { return }
        await activity.update(ActivityContent(state: state, staleDate: moment.staleDate))
    }

    private static func dismiss(_ activity: Activity<TripActivityAttributes>) async {
        TripActivityLog.forget(activity.segment)
        await activity.end(nil, dismissalPolicy: .immediate)
    }

    private static func close(_ activity: Activity<TripActivityAttributes>, context: Context, owner: Owner, finishesDay: Bool, now: Date) async {
        guard finishesDay, activity.activityState == .active, let input = context.input else {
            await dismiss(activity)
            return
        }
        TripActivityLog.forget(activity.segment)
        let state = TripActivitySource.state(TripActivityMoment(phase: .dayDone), day: owner.index, dayCount: input.dayCount, spend: context.spend)
        await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .after(now.addingTimeInterval(closeAfter)))
    }

    private static func alert(_ title: String, _ body: String) -> AlertConfiguration {
        AlertConfiguration(title: LocalizedStringResource(stringLiteral: title), body: LocalizedStringResource(stringLiteral: body), sound: silence)
    }

    private static func report(_ error: Error, _ name: StaticString) {
        log.error("\(name, privacy: .public) failed: \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
        Task { await NetworkDiagnostics.shared.record(.init(name), phase: "failed", error: error) }
    }
}

extension Activity where Attributes == TripActivityAttributes {
    var segment: DateInterval { DateInterval(start: attributes.segmentStart, end: attributes.segmentEnd) }
}
