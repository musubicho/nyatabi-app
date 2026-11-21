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
    public var tripDefault: TrackPrecision
    public var trips: [EntityID: TrackPrecision]
    public var today: [EntityID: DayOverride]
    public var everyday: TrackPrecision?
    public var pauseWhenStill: Bool
    public var suggestPlaces: Bool
    public var privacyZones: [PrivacyZone]
    public var simplifyAfter: TrackHistory
    public var autoFine: Bool
    public var readWorkouts: Bool

    public init(tripDefault: TrackPrecision = .saver, trips: [EntityID: TrackPrecision] = [:], today: [EntityID: DayOverride] = [:],
                everyday: TrackPrecision? = nil, pauseWhenStill: Bool = true, suggestPlaces: Bool = true,
                privacyZones: [PrivacyZone] = [], simplifyAfter: TrackHistory = .never, autoFine: Bool = false, readWorkouts: Bool = false) {
        self.tripDefault = tripDefault
        self.trips = trips
        self.today = today
        self.everyday = everyday
        self.pauseWhenStill = pauseWhenStill
        self.suggestPlaces = suggestPlaces
        self.privacyZones = privacyZones
        self.simplifyAfter = simplifyAfter
        self.autoFine = autoFine
        self.readWorkouts = readWorkouts
    }

    private enum CodingKeys: String, CodingKey {
        case tripDefault, trips, today, everyday, pauseWhenStill, suggestPlaces, privacyZones, simplifyAfter, autoFine, readWorkouts
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tripDefault = try container.decode(TrackPrecision.self, forKey: .tripDefault)
        trips = try container.decode([EntityID: TrackPrecision].self, forKey: .trips)
        today = try container.decode([EntityID: DayOverride].self, forKey: .today)
        everyday = try container.decodeIfPresent(TrackPrecision.self, forKey: .everyday)
        pauseWhenStill = try container.decode(Bool.self, forKey: .pauseWhenStill)
        suggestPlaces = try container.decode(Bool.self, forKey: .suggestPlaces)
        privacyZones = try container.decode([PrivacyZone].self, forKey: .privacyZones)
        simplifyAfter = try container.decode(TrackHistory.self, forKey: .simplifyAfter)
        autoFine = try container.decodeIfPresent(Bool.self, forKey: .autoFine) ?? false
        readWorkouts = try container.decodeIfPresent(Bool.self, forKey: .readWorkouts) ?? false
    }

    public func precision(for ledger: Ledger, now: Date) -> TrackPrecision {
        let day = LocalClock.string(now, in: HomePicker.zone(of: ledger))
        if let override = today[ledger.id], override.date == day { return override.precision }
        return trips[ledger.id] ?? tripDefault
    }
}

public struct ManualSession: Hashable, Sendable, Codable, Identifiable {
    public var id: EntityID
    public var ledgerId: EntityID?
    public var startsAt: Date
    public var endsAt: Date?

    public var isOuting: Bool { ledgerId == nil }

    public init(id: EntityID, ledgerId: EntityID?, startsAt: Date, endsAt: Date?) {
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

extension FootprintSettings {
    public func shownTripDefault(pro: Bool) -> TrackPrecision { pro ? tripDefault : .saver }

    public func shownEveryday(pro: Bool) -> TrackPrecision? { pro ? everyday : nil }
}

public enum FootprintPlan {
    public static func windows(ledgers: [Ledger], sessions: [ManualSession], settings: FootprintSettings, lowPower: Bool, pro: Bool, now: Date) -> [FootprintWindow] {
        let manual = pro ? Set(sessions.filter { $0.startsAt <= now && ($0.endsAt.map { $0 > now } ?? true) }.compactMap(\.ledgerId)) : []
        let outing = activeOuting(sessions: sessions, pro: pro, now: now) != nil
        return ledgers.compactMap { ledger in
            guard ledger.deletedAt == nil, ledger.archivedAt == nil else { return nil }
            let inTrip = if case .inProgress = TripStage(ledger: ledger, now: now) { true } else { false }
            guard inTrip || manual.contains(ledger.id) else { return nil }
            if outing { return FootprintWindow(ledgerId: ledger.id, precision: .fine) }
            return FootprintWindow(ledgerId: ledger.id, precision: lowPower || !pro ? .saver : settings.precision(for: ledger, now: now))
        }
    }

    public static func everyday(trips: [FootprintWindow], settings: FootprintSettings, lowPower: Bool, outing: ManualSession? = nil, moving: Bool = false) -> TrackPrecision? {
        guard trips.isEmpty else { return nil }
        if outing != nil { return .fine }
        guard let precision = settings.everyday else { return nil }
        if lowPower { return .saver }
        return moving && settings.autoFine ? .fine : precision
    }

    public static let outingCap: TimeInterval = 4 * 60 * 60

    public static func activeOuting(sessions: [ManualSession], pro: Bool, now: Date) -> ManualSession? {
        guard pro else { return nil }
        return sessions.last { $0.isOuting && $0.endsAt == nil && $0.startsAt <= now }
    }

    public enum MenuPick: Equatable, Sendable { case apply, upgrade, keep }

    public static func pick(_ choice: TrackPrecision?, shown: TrackPrecision?, pro: Bool) -> MenuPick {
        guard !pro else { return .apply }
        return choice == shown ? .keep : .upgrade
    }

    public static func recordingManually(_ ledgerId: EntityID, sessions: [ManualSession], pro: Bool) -> Bool {
        pro && sessions.contains { $0.ledgerId == ledgerId && $0.endsAt == nil }
    }

    public static func mode(_ windows: [FootprintWindow]) -> TrackPrecision? {
        guard !windows.isEmpty else { return nil }
        return windows.contains { $0.precision == .fine } ? .fine : .saver
    }
}

public struct FootprintCleanup: Hashable, Sendable {
    public var close: Set<EntityID>
    public var forget: Set<EntityID>
    public var closeOutings: Set<EntityID>

    public init(close: Set<EntityID>, forget: Set<EntityID>, closeOutings: Set<EntityID> = []) {
        self.close = close
        self.forget = forget
        self.closeOutings = closeOutings
    }
}

extension FootprintPlan {
    // A manual session only bridges the days before a trip; once the trip starts its dates take over, so a forgotten Stop can't keep GPS on forever.
    public static func cleanup(ledgers: [Ledger], sessions: [ManualSession], now: Date) -> FootprintCleanup {
        let live = Dictionary(ledgers.filter { $0.deletedAt == nil }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var cleanup = FootprintCleanup(close: [], forget: [])
        for session in sessions {
            guard let ledgerId = session.ledgerId else {
                if session.endsAt == nil, now.timeIntervalSince(session.startsAt) >= outingCap { cleanup.closeOutings.insert(session.id) }
                continue
            }
            guard let ledger = live[ledgerId] else { cleanup.forget.insert(ledgerId); continue }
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
    case coarse, visit, fine, watch, imported, workout
}

public struct TrackPoint: Hashable, Sendable {
    public var at: Date
    public var latitude: Double
    public var longitude: Double
    public var accuracy: Double
    public var source: TrackSource
    public var segmentID: String?

    public init(at: Date, latitude: Double, longitude: Double, accuracy: Double, source: TrackSource, segmentID: String? = nil) {
        self.at = at
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.source = source
        self.segmentID = segmentID
    }

    public static func distance(_ points: [TrackPoint]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + haversine($1.0, $1.1) }
    }

    public var point: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }

    static func haversine(_ a: TrackPoint, _ b: TrackPoint) -> Double {
        a.point.meters(to: b.point)
    }
}
