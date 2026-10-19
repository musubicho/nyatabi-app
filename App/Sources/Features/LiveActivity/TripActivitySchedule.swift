import Foundation

enum TripActivitySchedule {
    static let limit = 4

    struct Plan: Hashable, Sendable {
        var startNow: DateInterval?
        var schedule: [DateInterval] = []
        var end: [DateInterval] = []
    }

    static func reconcile(today: [DateInterval], tomorrow: DateInterval?, existing: [DateInterval], now: Date, canSchedule: Bool,
                          foreground: Bool) -> Plan {
        guard foreground else { return Plan(end: existing.filter { $0.end <= now }) }
        let desired = (today + [tomorrow].compactMap(\.self)).filter { $0.end > now }
        let current = desired.first { $0.start <= now }
        let future = desired.filter { $0.start > now }
        let budget = max(0, limit - future.filter(existing.contains).count)
        return Plan(startNow: current.flatMap { existing.contains($0) ? nil : $0 },
                    schedule: canSchedule ? Array(future.filter { !existing.contains($0) }.prefix(budget)) : [],
                    end: existing.filter { !desired.contains($0) })
    }

    static func finishesDay(_ segment: DateInterval, dayEnd: Date, now: Date) -> Bool {
        segment.end == dayEnd && now >= segment.end
    }

    static func segments(carry: TripActivityDay?, today: TripActivityDay?, now: Date) -> [DateInterval] {
        (carry?.segments.filter { $0.end > now } ?? []) + (today?.segments ?? [])
    }

    static func departureReminder(_ stops: [TripStop], at now: Date, lead: TimeInterval) -> TripStop? {
        stops.first { $0.kind.isTransport && now < $0.start && now >= $0.start.addingTimeInterval(-lead) }
    }
}
