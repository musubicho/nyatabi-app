import Foundation
import LedgerDomain

struct TripPoint: Hashable, Sendable {
    var latitude: Double
    var longitude: Double
}

struct TripStop: Hashable, Sendable {
    var id: EntityID
    var kind: PlanKind
    var title: String
    var start: Date
    var end: Date?
    var origin: TripPoint?
    var destination: TripPoint?
}

struct TransitFacts: Hashable, Sendable {
    var arrived: Set<EntityID> = []
    var atOrigin: Bool?
    var boarded = false
    var moving = false
    var remainingMeters: Double?
    var speed: Double?
    var atLodging = false
}

struct TripActivityMoment: Hashable, Sendable {
    var phase: TripActivityPhase
    var plan: TripStop?
    var later: TripStop?
    var progress: TripActivityProgress?
    var staleDate: Date?
}

struct TripActivityDay: Hashable, Sendable {
    var start: Date
    var end: Date
    var segments: [DateInterval]
}

enum TripActivityPlanner {
    static let lead: TimeInterval = 2 * 3600
    static let tail: TimeInterval = 2 * 3600
    static let segmentCap: TimeInterval = 7.5 * 3600
    static let missedAfter: TimeInterval = 10 * 60
    static let delayCap: TimeInterval = 2 * 3600
    static let farFromDestination: Double = 2_000
    static let openRideCap: TimeInterval = 4 * 3600
    static let earliestArrival: TimeInterval = 3600

    static func day(_ stops: [TripStop]) -> TripActivityDay? {
        let stops = stops.sorted { $0.start < $1.start }
        guard let first = stops.first, let last = stops.last else { return nil }
        let start = first.start.addingTimeInterval(-lead)
        let arrivals = stops.filter(\.kind.isTransport).compactMap(\.end)
        let end = max(last.start.addingTimeInterval(tail), arrivals.max() ?? .distantPast)
        let cuts = Set(arrivals.filter { $0 > start && $0 < end }).sorted()
        var segments: [DateInterval] = []
        var cursor = start
        for boundary in cuts + [end] {
            while boundary.timeIntervalSince(cursor) > segmentCap {
                let limit = cursor.addingTimeInterval(segmentCap)
                let cut = stops.map(\.start).filter { $0 > cursor && $0 <= limit }.max() ?? limit
                segments.append(DateInterval(start: cursor, end: cut))
                cursor = cut
            }
            segments.append(DateInterval(start: cursor, end: boundary))
            cursor = boundary
        }
        return TripActivityDay(start: start, end: end, segments: segments)
    }

    static func moment(_ stops: [TripStop], at now: Date, facts: TransitFacts) -> TripActivityMoment {
        let stops = stops.sorted { $0.start < $1.start }
        if let ride = stops.first(where: { riding($0, stops: stops, at: now, facts: facts) }) {
            return rideMoment(ride, stops: stops, at: now, facts: facts)
        }
        let pending = stops.filter { $0.start > now && !facts.arrived.contains($0.id) }
        guard let next = pending.first else { return TripActivityMoment(phase: .dayDone) }
        return TripActivityMoment(phase: .upcoming, plan: next, later: pending.dropFirst().first, staleDate: next.start)
    }

    private static func riding(_ stop: TripStop, stops: [TripStop], at now: Date, facts: TransitFacts) -> Bool {
        guard stop.kind.isTransport, stop.start <= now, !facts.arrived.contains(stop.id) else { return false }
        guard let end = stop.end else { return now < openRideEnd(stop, in: stops) }
        if now < end { return true }
        guard stop.kind != .flight, facts.moving, (facts.remainingMeters ?? 0) > farFromDestination else { return false }
        return now < end.addingTimeInterval(delayCap)
    }

    private static func rideMoment(_ ride: TripStop, stops: [TripStop], at now: Date, facts: TransitFacts) -> TripActivityMoment {
        let later = following(ride, in: stops)
        guard let end = ride.end else {
            return TripActivityMoment(phase: .departed, plan: ride, later: later, staleDate: openRideEnd(ride, in: stops))
        }
        let stranded = ride.kind != .flight && facts.atOrigin == true && !facts.boarded
        if stranded, now >= ride.start.addingTimeInterval(missedAfter) {
            return TripActivityMoment(phase: .missedDeparture, plan: ride, later: later, staleDate: end)
        }
        var arrival = max(end, now)
        if ride.kind != .flight, let remaining = facts.remainingMeters, let speed = facts.speed, speed > 1 {
            let estimate = now.addingTimeInterval(remaining / speed)
            arrival = min(max(estimate, max(now, end.addingTimeInterval(-earliestArrival))), end.addingTimeInterval(delayCap))
        }
        let progress = TripActivityProgress(startedAt: ride.start, arrival: arrival, remainingMeters: ride.kind == .flight ? nil : facts.remainingMeters)
        return TripActivityMoment(phase: .onBoard, plan: ride, later: later, progress: progress, staleDate: arrival)
    }

    static func openRideEnd(_ stop: TripStop, in stops: [TripStop]) -> Date {
        min(following(stop, in: stops)?.start ?? .distantFuture, stop.start.addingTimeInterval(openRideCap))
    }

    private static func following(_ stop: TripStop, in stops: [TripStop]) -> TripStop? {
        stops.first { $0.start > stop.start && $0.id != stop.id }
    }
}
