import ActivityKit
import Foundation

enum OutingShape {
    struct Point: Codable, Hashable, Sendable {
        var x: Double
        var y: Double
    }

    static func sample(_ coordinates: [(latitude: Double, longitude: Double)], limit: Int) -> [Point] {
        guard !coordinates.isEmpty, limit > 1 else { return [] }
        let step = max(1, Int((Double(coordinates.count) / Double(limit - 1)).rounded(.up)))
        var picked = stride(from: 0, to: coordinates.count, by: step).map { coordinates[$0] }
        if let last = coordinates.last, picked.count < coordinates.count { picked.append(last) }
        let latitudes = picked.map(\.latitude), longitudes = picked.map(\.longitude)
        guard let minLat = latitudes.min(), let maxLat = latitudes.max(), let minLon = longitudes.min(), let maxLon = longitudes.max() else { return [] }
        let scale = max(maxLat - minLat, maxLon - minLon)
        guard scale > 0 else { return picked.map { _ in Point(x: 0.5, y: 0.5) } }
        let offsetX = (1 - (maxLon - minLon) / scale) / 2, offsetY = (1 - (maxLat - minLat) / scale) / 2
        return picked.map { Point(x: offsetX + ($0.longitude - minLon) / scale, y: offsetY + (maxLat - $0.latitude) / scale) }
    }
}

struct OutingActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        var meters: Double
        var shape: [OutingShape.Point]
    }

    var startedAt: Date
    var stopsAt: Date
}
