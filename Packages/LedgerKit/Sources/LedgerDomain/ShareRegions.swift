import Foundation

public struct ShareRegion: Hashable, Sendable {
    public var id: String
    public var names: [String: String]
    public var rings: [[GeoPoint]]
    public let bounds: (minLatitude: Double, minLongitude: Double, maxLatitude: Double, maxLongitude: Double)

    public init(id: String, names: [String: String], rings: [[GeoPoint]]) {
        self.id = id
        self.names = names
        self.rings = rings
        let points = rings.joined()
        bounds = (points.map(\.latitude).min() ?? 0, points.map(\.longitude).min() ?? 0,
                  points.map(\.latitude).max() ?? 0, points.map(\.longitude).max() ?? 0)
    }

    public func name(for language: String) -> String {
        names[language] ?? names["en"] ?? id
    }

    public func contains(_ point: GeoPoint) -> Bool {
        guard bounds.minLatitude <= point.latitude, point.latitude <= bounds.maxLatitude,
              bounds.minLongitude <= point.longitude, point.longitude <= bounds.maxLongitude else { return false }
        var inside = false
        for ring in rings where ring.count > 2 {
            var previous = ring[ring.count - 1]
            for current in ring {
                if (current.latitude > point.latitude) != (previous.latitude > point.latitude),
                   point.longitude < (previous.longitude - current.longitude) * (point.latitude - current.latitude)
                   / (previous.latitude - current.latitude) + current.longitude {
                    inside.toggle()
                }
                previous = current
            }
        }
        return inside
    }

    public static func == (lhs: ShareRegion, rhs: ShareRegion) -> Bool { lhs.id == rhs.id }

    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public enum ShareRegionLevel: Hashable, Sendable { case week, visited }

public enum ShareRegions {
    public static let weekDays = 7

    public static func region(containing point: GeoPoint, in regions: [ShareRegion]) -> ShareRegion? {
        regions.first { $0.contains(point) }
    }

    public static func levels(_ regions: [ShareRegion], points: [TrackPoint], timeZone: TimeZone) -> [String: ShareRegionLevel] {
        struct Cell: Hashable {
            var day: String
            var latitude: Int
            var longitude: Int
        }
        let cells = Set(points.map { Cell(day: LocalClock.string($0.at, in: timeZone), latitude: Int(($0.latitude * 50).rounded()),
                                         longitude: Int(($0.longitude * 50).rounded())) })
        var days: [String: Set<String>] = [:]
        for cell in cells {
            let point = GeoPoint(latitude: Double(cell.latitude) / 50, longitude: Double(cell.longitude) / 50)
            if let region = region(containing: point, in: regions) { days[region.id, default: []].insert(cell.day) }
        }
        return days.mapValues { $0.count >= weekDays ? .week : .visited }
    }
}
