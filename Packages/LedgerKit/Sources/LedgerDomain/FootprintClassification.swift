import Foundation

public enum FootprintScene: String, Codable, CaseIterable, Sendable { case everyday, trip, uncertain }
public enum FootprintRole: String, Codable, CaseIterable, Sendable { case residence, routine, temporary, visit, transit, uncertain }
public enum FootprintContext: String, Codable, CaseIterable, Sendable { case trip, complete, uncertain }
public enum FootprintEvidence: String, Codable, Sendable {
    case repeated, overnight, nearby, away, extended, stopped, moving, insufficient, declared, ledger, manual, conflict, presence, excursion, connection, home
}

public struct FootprintFix: Hashable, Codable, Sendable {
    public var at: Date
    public var point: GeoPoint

    public var key: String {
        let latitude = point.latitude == 0 ? 0.0 : point.latitude, longitude = point.longitude == 0 ? 0.0 : point.longitude
        return "\(at.timeIntervalSince1970.bitPattern)|\(latitude.bitPattern)|\(longitude.bitPattern)"
    }

    public init(_ point: TrackPoint) {
        at = point.at
        self.point = point.point
    }
}

public struct FootprintAssessment: Hashable, Codable, Sendable {
    public var fix: FootprintFix
    public var center: GeoPoint
    public var scene: FootprintScene
    public var role: FootprintRole
    public var evidence: FootprintEvidence
    public var staySeconds: TimeInterval

    public init(fix: FootprintFix, center: GeoPoint, scene: FootprintScene, role: FootprintRole,
                evidence: FootprintEvidence, staySeconds: TimeInterval = 0) {
        self.fix = fix
        self.center = center
        self.scene = scene
        self.role = role
        self.evidence = evidence
        self.staySeconds = staySeconds
    }
}

public struct FootprintCorrection: Hashable, Codable, Sendable, Identifiable {
    public var id: UUID
    public var range: DateInterval
    public var center: GeoPoint?
    public var radius: Double
    public var scene: FootprintScene?
    public var role: FootprintRole?

    public init(id: UUID = UUID(), range: DateInterval, center: GeoPoint? = nil, radius: Double = 200,
                scene: FootprintScene? = nil, role: FootprintRole? = nil) {
        self.id = id
        self.range = range
        self.center = center
        self.radius = radius
        self.scene = scene
        self.role = role
    }

    public func contains(_ fix: FootprintFix) -> Bool {
        range.start <= fix.at && fix.at < range.end && (center.map { $0.meters(to: fix.point) <= radius } ?? true)
    }

    // The most specific correction decides: one place before everywhere, then the shorter range. Equally specific ones that disagree conflict.
    var specificity: (Int, TimeInterval) { (center == nil ? 1 : 0, range.duration) }

    func sameSpecificity(as other: Self) -> Bool { specificity == other.specificity }

    public static func covered(by range: DateInterval, at center: GeoPoint?, in corrections: [Self]) -> [Self] {
        corrections.filter { correction in
            guard range.start <= correction.range.start, correction.range.end <= range.end else { return false }
            guard let center else { return correction.center == nil }
            return correction.center.map { $0.meters(to: center) <= correction.radius } ?? false
        }
    }

    public static func hasConflicts(_ corrections: [Self]) -> Bool {
        for (index, left) in corrections.enumerated() {
            for right in corrections.dropFirst(index + 1) where left.sameSpecificity(as: right) {
                guard left.range.start < right.range.end, right.range.start < left.range.end else { continue }
                if let first = left.center, let second = right.center, first.meters(to: second) > left.radius + right.radius { continue }
                if let first = left.scene, let second = right.scene, first != second { return true }
                if let first = left.role, let second = right.role, first != second { return true }
            }
        }
        return false
    }

    public static func apply(_ corrections: [Self], to assessment: FootprintAssessment) -> FootprintAssessment {
        let matches = corrections.filter { $0.contains(assessment.fix) }.sorted { $0.specificity < $1.specificity }
        guard !matches.isEmpty else { return assessment }
        func decide<Value: Hashable>(_ value: KeyPath<Self, Value?>) -> (Value?, Bool) {
            guard let top = matches.first(where: { $0[keyPath: value] != nil }) else { return (nil, false) }
            let tier = Set(matches.filter { $0.sameSpecificity(as: top) }.compactMap { $0[keyPath: value] })
            return (top[keyPath: value], tier.count > 1)
        }
        let (scene, sceneConflict) = decide(\.scene), (role, roleConflict) = decide(\.role)
        var result = assessment
        if sceneConflict || roleConflict {
            result.scene = .uncertain
            result.role = .uncertain
            result.evidence = .conflict
        } else {
            result.scene = scene ?? result.scene
            result.role = role ?? result.role
            result.evidence = .manual
        }
        return result
    }

    public static func fragments(_ corrections: [Self], of assessment: FootprintAssessment) -> [FootprintAssessment] {
        guard assessment.staySeconds > 0 else { return [apply(corrections, to: assessment)] }
        let start = assessment.fix.at, end = start.addingTimeInterval(assessment.staySeconds)
        var cuts: Set<Date> = [start, end]
        for correction in corrections {
            if let center = correction.center, center.meters(to: assessment.fix.point) > correction.radius { continue }
            for date in [correction.range.start, correction.range.end] where start < date && date < end { cuts.insert(date) }
        }
        let dates = cuts.sorted()
        return zip(dates, dates.dropFirst()).map { start, end in
            var fragment = assessment
            fragment.fix.at = start
            fragment.staySeconds = end.timeIntervalSince(start)
            return apply(corrections, to: fragment)
        }
    }
}

public struct FootprintHome: Hashable, Codable, Sendable {
    public var center: GeoPoint
    public var radius: Double
    public var period: DateInterval

    public init(center: GeoPoint, radius: Double, period: DateInterval) {
        self.center = center
        self.radius = radius
        self.period = period
    }

    public func contains(_ fix: FootprintFix) -> Bool {
        period.start <= fix.at && fix.at < period.end && center.meters(to: fix.point) <= radius
    }
}

public struct FootprintAnalysisInput: Sendable {
    public var points: [TrackPoint]
    public var trips: [DateInterval]
    public var contexts: [FootprintFix: FootprintContext]
    public var timeZones: [String: String]
    public var corrections: [FootprintCorrection]
    public var stays: [Stay]
    public var homes: [FootprintHome]

    public init(points: [TrackPoint], trips: [DateInterval] = [], contexts: [FootprintFix: FootprintContext] = [:],
                timeZones: [String: String] = [:], corrections: [FootprintCorrection] = [], stays: [Stay] = [], homes: [FootprintHome] = []) {
        self.points = points
        self.trips = trips
        self.contexts = contexts
        self.timeZones = timeZones
        self.corrections = corrections
        self.stays = stays
        self.homes = homes
    }

    public static func geocodeKey(_ point: GeoPoint) -> String { String(format: "%.2f,%.2f", point.latitude, point.longitude) }
}
