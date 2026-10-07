import Foundation

public enum TrackPrecision: String, Hashable, Sendable, Codable, CaseIterable {
    case saver, fine
}

public struct DayOverride: Hashable, Sendable, Codable {
    public var date: String
    public var precision: TrackPrecision

    public init(date: String, precision: TrackPrecision) {
        self.date = date
        self.precision = precision
    }
}

public struct FootprintSettings: Hashable, Sendable, Codable {
    public var global: TrackPrecision
    public var trips: [EntityID: TrackPrecision]
    public var today: [EntityID: DayOverride]

    public init(global: TrackPrecision = .saver, trips: [EntityID: TrackPrecision] = [:], today: [EntityID: DayOverride] = [:]) {
        self.global = global
        self.trips = trips
        self.today = today
    }

    public func precision(for ledger: Ledger, now: Date) -> TrackPrecision {
        let day = LocalClock.string(now, in: HomePicker.zone(of: ledger))
        if let override = today[ledger.id], override.date == day { return override.precision }
        return trips[ledger.id] ?? global
    }
}

public struct ManualSession: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var ledgerId: EntityID
    public var startsAt: Date
    public var endsAt: Date?

    public init(id: EntityID, ledgerId: EntityID, startsAt: Date, endsAt: Date?) {
        self.id = id
        self.ledgerId = ledgerId
        self.startsAt = startsAt
        self.endsAt = endsAt
    }
}

public struct FootprintWindow: Hashable, Sendable {
    public var ledgerId: EntityID
    public var precision: TrackPrecision

    public init(ledgerId: EntityID, precision: TrackPrecision) {
        self.ledgerId = ledgerId
        self.precision = precision
    }
}

public enum FootprintPlan {
    public static func windows(ledgers: [Ledger], sessions: [ManualSession], settings: FootprintSettings, lowPower: Bool, now: Date) -> [FootprintWindow] {
        let manual = Set(sessions.filter { $0.startsAt <= now && ($0.endsAt.map { $0 > now } ?? true) }.map(\.ledgerId))
        return ledgers.compactMap { ledger in
            guard ledger.deletedAt == nil, ledger.archivedAt == nil else { return nil }
            let inTrip = if case .inProgress = TripStage(ledger: ledger, now: now) { true } else { false }
            guard inTrip || manual.contains(ledger.id) else { return nil }
            return FootprintWindow(ledgerId: ledger.id, precision: lowPower ? .saver : settings.precision(for: ledger, now: now))
        }
    }

    public static func mode(_ windows: [FootprintWindow]) -> TrackPrecision? {
        guard !windows.isEmpty else { return nil }
        return windows.contains { $0.precision == .fine } ? .fine : .saver
    }
}

public struct FootprintCleanup: Hashable, Sendable {
    public var close: Set<EntityID>
    public var forget: Set<EntityID>

    public init(close: Set<EntityID>, forget: Set<EntityID>) {
        self.close = close
        self.forget = forget
    }
}

extension FootprintPlan {
    // A manual session only bridges the days before a trip; once the trip starts its dates take over, so a forgotten Stop can't keep GPS on forever.
    public static func cleanup(ledgers: [Ledger], sessions: [ManualSession], now: Date) -> FootprintCleanup {
        let live = Dictionary(ledgers.filter { $0.deletedAt == nil }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var cleanup = FootprintCleanup(close: [], forget: [])
        for session in sessions {
            guard let ledger = live[session.ledgerId] else { cleanup.forget.insert(session.ledgerId); continue }
            guard session.endsAt == nil else { continue }
            if case .upcoming = TripStage(ledger: ledger, now: now) { continue }
            if ledger.isTrip || ledger.archivedAt != nil { cleanup.close.insert(ledger.id) }
        }
        return cleanup
    }

    public static func day(_ date: String, in ledger: Ledger) -> DateInterval? {
        let zone = HomePicker.zone(of: ledger).identifier
        guard let next = LocalClock.adding(days: 1, to: date), let start = LocalClock.instant(date, "00:00", zone),
              let end = LocalClock.instant(next, "00:00", zone) else { return nil }
        return DateInterval(start: start, end: end)
    }

    public static func intervals(for ledger: Ledger, sessions: [ManualSession], now: Date) -> [DateInterval] {
        let zone = HomePicker.zone(of: ledger).identifier
        let trip = ledger.startsOn.flatMap { start in
            ledger.endsOn.flatMap { LocalClock.adding(days: 1, to: $0) }.flatMap { after in
                LocalClock.instant(start, "00:00", zone).flatMap { from in
                    LocalClock.instant(after, "00:00", zone).flatMap { to in from < to ? DateInterval(start: from, end: to) : nil }
                }
            }
        }
        let manual = sessions.filter { $0.ledgerId == ledger.id }.compactMap { session -> DateInterval? in
            let end = session.endsAt ?? now
            return session.startsAt < end ? DateInterval(start: session.startsAt, end: end) : nil
        }
        return (trip.map { [$0] } ?? []) + manual
    }
}

public enum TrackSource: String, Hashable, Sendable, Codable {
    case coarse, visit, fine
}

public struct TrackPoint: Hashable, Sendable {
    public var at: Date
    public var latitude: Double
    public var longitude: Double
    public var accuracy: Double
    public var source: TrackSource

    public init(at: Date, latitude: Double, longitude: Double, accuracy: Double, source: TrackSource) {
        self.at = at
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.source = source
    }

    public static func distance(_ points: [TrackPoint]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + haversine($1.0, $1.1) }
    }

    private static func haversine(_ a: TrackPoint, _ b: TrackPoint) -> Double {
        let radians = Double.pi / 180
        let dLat = (b.latitude - a.latitude) * radians, dLon = (b.longitude - a.longitude) * radians
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(a.latitude * radians) * cos(b.latitude * radians) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * 6_371_000 * asin(min(1, sqrt(h)))
    }
}
