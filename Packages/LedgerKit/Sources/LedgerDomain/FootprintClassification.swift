import Foundation

public enum FootprintScene: String, Codable, CaseIterable, Sendable { case everyday, trip, uncertain }
public enum FootprintRole: String, Codable, CaseIterable, Sendable { case residence, routine, temporary, visit, transit, uncertain }
public enum FootprintContext: String, Codable, CaseIterable, Sendable { case trip, complete, uncertain }
public enum FootprintEvidence: String, Codable, Sendable {
    case repeated, overnight, nearby, away, extended, stopped, moving, insufficient, declared, ledger, manual, conflict, presence, excursion, connection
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

    public static func hasConflicts(_ corrections: [Self]) -> Bool {
        for (index, left) in corrections.enumerated() {
            for right in corrections.dropFirst(index + 1) {
                guard left.range.start < right.range.end, right.range.start < left.range.end else { continue }
                if let first = left.center, let second = right.center, first.meters(to: second) > left.radius + right.radius { continue }
                if let first = left.scene, let second = right.scene, first != second { return true }
                if let first = left.role, let second = right.role, first != second { return true }
            }
        }
        return false
    }

    public static func apply(_ corrections: [Self], to assessment: FootprintAssessment) -> FootprintAssessment {
        let matches = corrections.filter { $0.contains(assessment.fix) }
        let scenes = Set(matches.compactMap(\.scene)), roles = Set(matches.compactMap(\.role))
        var result = assessment
        if scenes.count > 1 || roles.count > 1 {
            result.scene = .uncertain
            result.role = .uncertain
            result.evidence = .conflict
        } else if !matches.isEmpty {
            result.scene = scenes.first ?? result.scene
            result.role = roles.first ?? result.role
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

public struct FootprintAnalysisInput: Sendable {
    public var points: [TrackPoint]
    public var trips: [DateInterval]
    public var contexts: [FootprintFix: FootprintContext]
    public var timeZones: [String: String]
    public var corrections: [FootprintCorrection]
    public var stays: [Stay]

    public init(points: [TrackPoint], trips: [DateInterval] = [], contexts: [FootprintFix: FootprintContext] = [:],
                timeZones: [String: String] = [:], corrections: [FootprintCorrection] = [], stays: [Stay] = []) {
        self.points = points
        self.trips = trips
        self.contexts = contexts
        self.timeZones = timeZones
        self.corrections = corrections
        self.stays = stays
    }

    public static func geocodeKey(_ point: GeoPoint) -> String { String(format: "%.2f,%.2f", point.latitude, point.longitude) }
}
