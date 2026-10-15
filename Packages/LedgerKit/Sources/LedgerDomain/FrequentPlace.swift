import Foundation

public struct GeoPoint: Hashable, Sendable, Codable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public func meters(to other: GeoPoint) -> Double {
        let radians = Double.pi / 180
        let dLat = (other.latitude - latitude) * radians, dLon = (other.longitude - longitude) * radians
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(latitude * radians) * cos(other.latitude * radians) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * 6_371_000 * asin(min(1, sqrt(h)))
    }
}

public struct FrequentPlace: Hashable, Sendable, Identifiable {
    public enum Kind: String, Hashable, Sendable, CaseIterable { case home, work, other }
    public enum Origin: String, Hashable, Sendable { case learned, pinned }
    public enum State: String, Hashable, Sendable { case suggested, confirmed, dismissed }

    public var id: EntityID
    public var kind: Kind
    public var name: String?
    public var center: GeoPoint
    public var radius: Double
    public var origin: Origin
    public var state: State
    public var createdAt: Date

    public init(id: EntityID, kind: Kind, name: String?, center: GeoPoint, radius: Double, origin: Origin, state: State, createdAt: Date) {
        self.id = id
        self.kind = kind
        self.name = name
        self.center = center
        self.radius = radius
        self.origin = origin
        self.state = state
        self.createdAt = createdAt
    }

    public func contains(_ point: GeoPoint) -> Bool {
        center.meters(to: point) <= radius
    }
}

public struct LifetimeCity: Hashable, Sendable {
    public var countryCode: String
    public var city: String
    public var firstAt: Date
    public var lastAt: Date
    public var center: GeoPoint

    public var visits: [DateInterval]

    public init(countryCode: String, city: String, firstAt: Date, lastAt: Date, center: GeoPoint, visits: [DateInterval]? = nil) {
        self.countryCode = countryCode
        self.city = city
        self.firstAt = firstAt
        self.lastAt = lastAt
        self.center = center
        self.visits = visits ?? Array(Set([firstAt, lastAt])).sorted().map { DateInterval(start: $0, end: $0) }
    }

    public func overlaps(_ range: DateInterval) -> Bool { visits.contains { $0.start < range.end && $0.end >= range.start } }
}
