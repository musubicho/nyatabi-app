import Foundation

/// A map projection of saved plans. Missing locations remain in the sequence so
/// drawing a route never silently skips an unresolved stop.
public struct JourneyMapDay: Hashable, Sendable, Identifiable {
    public enum Role: String, Hashable, Sendable, Codable {
        case visit, departure, arrival, checkIn, checkOut, stay
    }

    public struct Event: Hashable, Sendable, Identifiable {
        public var plan: Plan
        public var role: Role
        public var date: String
        public var place: Place?
        public var instant: Date?
        public var availableAt: Date?
        public var number: Int?

        public var id: String { "\(plan.id):\(role.rawValue):\(date)" }
        public var time: String? {
            switch role {
            case .arrival, .checkOut: plan.endTime
            case .stay: nil
            default: plan.startTime
            }
        }
        public var timeZone: String? {
            switch role {
            case .arrival, .checkOut: plan.endTimeZone ?? plan.timeZone
            default: plan.timeZone
            }
        }
    }

    public struct Leg: Hashable, Sendable, Identifiable {
        public var from: Event
        public var to: Event
        public var transport: PlanKind?
        public var id: String { "\(from.id)>\(to.id)" }
        public var plannedDuration: TimeInterval? {
            guard transport != nil, let start = from.instant, let end = to.instant, end > start else { return nil }
            return end.timeIntervalSince(start)
        }
        /// Preferences survive time edits, but never move to another pair of places.
        public var preferenceKey: String {
            "\(id):\(from.place?.latitude ?? 0),\(from.place?.longitude ?? 0)>\(to.place?.latitude ?? 0),\(to.place?.longitude ?? 0)"
        }
        public var cacheKey: String { "\(preferenceKey):\(to.instant?.timeIntervalSince1970 ?? 0)" }
    }

    public var date: String
    public var events: [Event]
    public var legs: [Leg]
    public var canceled: [Plan]
    public var conflicts: Set<String>
    public var id: String { date }
    public var located: [Event] { events.filter { $0.place != nil } }

    public init(date: String, plans: [Plan], places: [EntityID: Place], timeZone: String) {
        self.date = date
        events = []
        legs = []
        conflicts = []
        canceled = plans.filter { $0.deletedAt == nil && $0.canceledAt != nil && $0.startDate == date }.sorted { $0.id < $1.id }
        for plan in plans where plan.deletedAt == nil && plan.canceledAt == nil {
            let start = plan.draft.startInstant(defaultTimeZone: timeZone)
            let end = plan.draft.endInstant(defaultTimeZone: timeZone)
            func add(_ role: Role, placeId: EntityID?, instant: Date?, availableAt: Date? = nil) {
                events.append(Event(plan: plan, role: role, date: date, place: placeId.flatMap { places[$0] },
                                    instant: instant, availableAt: availableAt ?? instant, number: nil))
            }
            if plan.kind == .lodging {
                if plan.startDate == date { add(.checkIn, placeId: plan.placeId, instant: start) }
                else if let first = plan.startDate, let last = plan.endDate, first < date, date < last {
                    add(.stay, placeId: plan.placeId, instant: nil)
                }
                if plan.endDate == date { add(.checkOut, placeId: plan.placeId, instant: end) }
            } else if plan.kind.isTransport {
                if plan.startDate == date { add(.departure, placeId: plan.placeId, instant: start, availableAt: end ?? start) }
                if plan.endDate == date { add(.arrival, placeId: plan.endPlaceId, instant: end) }
            } else if plan.startDate == date {
                add(.visit, placeId: plan.placeId, instant: start, availableAt: end ?? start)
            }
        }
        events.sort {
            if ($0.instant == nil) != ($1.instant == nil) { return $0.instant != nil }
            if let lhs = $0.instant, let rhs = $1.instant, lhs != rhs { return lhs < rhs }
            return $0.id < $1.id
        }
        var numbers: [EntityID: Int] = [:]
        for index in events.indices where events[index].instant != nil {
            let planId = events[index].plan.id
            if numbers[planId] == nil { numbers[planId] = numbers.count + 1 }
            events[index].number = numbers[planId]
        }
        let timed = events.filter { $0.instant != nil }
        for (index, from) in timed.enumerated() {
            for to in timed.dropFirst(index + 1) where from.plan.id != to.plan.id {
                if let start = from.instant, let end = from.availableAt, let next = to.instant,
                   next == start || next < end {
                    conflicts.formUnion([from.id, to.id])
                }
            }
        }
        for pair in zip(timed, timed.dropFirst()) {
            let (from, to) = pair
            // A transport plan is a barrier: only its actual arrival may connect
            // to the next stop, and only a departure may have an inbound leg.
            if from.role == .departure || to.role == .arrival { continue }
            if conflicts.contains(from.id) || conflicts.contains(to.id) { continue }
            guard let start = from.availableAt, let end = to.instant, start < end else {
                conflicts.formUnion([from.id, to.id]); continue
            }
            guard from.place != nil, to.place != nil else { continue }
            legs.append(Leg(from: from, to: to, transport: nil))
        }
        for departure in events where departure.role == .departure {
            guard let arrival = events.first(where: { $0.plan.id == departure.plan.id && $0.role == .arrival }),
                  departure.place != nil, arrival.place != nil else { continue }
            if let start = departure.instant, let end = arrival.instant, end <= start {
                conflicts.formUnion([departure.id, arrival.id]); continue
            }
            legs.append(Leg(from: departure, to: arrival, transport: departure.plan.kind))
        }
    }

    public static func dates(plans: [Plan], including dates: [String]) -> [String] {
        Set(dates + plans.filter { $0.deletedAt == nil }.flatMap { plan in
            [plan.startDate, plan.kind.isTransport || plan.kind == .lodging ? plan.endDate : nil].compactMap { $0 }
        }).sorted()
    }
}
