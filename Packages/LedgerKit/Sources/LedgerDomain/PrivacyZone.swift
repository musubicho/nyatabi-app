import Foundation

public struct PrivacyZone: Hashable, Sendable, Codable, Identifiable {
    public static let radii: [Double] = [200, 300, 500, 1_000]

    public var id: EntityID
    public var name: String
    public var center: GeoPoint
    public var radius: Double

    public init(id: EntityID, name: String, center: GeoPoint, radius: Double) {
        self.id = id
        self.name = name
        self.center = center
        self.radius = radius
    }

    public func contains(_ point: GeoPoint) -> Bool {
        center.meters(to: point) <= radius
    }

    public struct Masked: Sendable {
        public var points: [TrackPoint]
        public var waypoints: [TrackWaypoint]
        public var breaks: Set<Int>
    }

    public static func mask(_ points: [TrackPoint], waypoints: [TrackWaypoint], zones: [PrivacyZone]) -> Masked {
        guard !zones.isEmpty else { return Masked(points: points, waypoints: waypoints, breaks: []) }
        let hidden = { (point: GeoPoint) in zones.contains { $0.contains(point) } }
        var kept: [TrackPoint] = []
        var breaks: Set<Int> = []
        var dropped = false
        for point in points {
            if hidden(point.point) {
                dropped = true
                continue
            }
            if dropped, !kept.isEmpty { breaks.insert(kept.count) }
            dropped = false
            kept.append(point)
        }
        return Masked(points: kept, waypoints: waypoints.filter { !hidden(GeoPoint(latitude: $0.latitude, longitude: $0.longitude)) }, breaks: breaks)
    }
}

public enum TrackHistory: String, Hashable, Sendable, Codable, CaseIterable {
    case never, year, quarter

    public func cutoff(now: Date) -> Date? {
        switch self {
        case .never: nil
        case .year: now.addingTimeInterval(-365 * 86_400)
        case .quarter: now.addingTimeInterval(-90 * 86_400)
        }
    }
}
