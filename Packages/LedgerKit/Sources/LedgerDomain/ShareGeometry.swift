import CoreGraphics
import Foundation

public struct ShareProjection: Sendable {
    public static let loupeThreshold: CGFloat = 60

    public let focus: CGRect
    public let visible: CGRect
    public let canvas: CGRect

    public init(coordinates: [GeoPoint], frame: CGRect, canvas: CGRect, zoomOut: Double = 1, minimumMeters: Double = 2_000,
                anchor: CGPoint? = nil, trim: Double = 0.03) {
        self.canvas = canvas
        let units = coordinates.map(Self.unit)
        let xs = units.map(\.x).sorted(), ys = units.map(\.y).sorted()
        let low = Int(Double(units.count) * trim), high = max(low, units.count - 1 - low)
        let focus = units.isEmpty ? CGRect(x: 0.5, y: 0.5, width: 0, height: 0)
            : CGRect(x: xs[low], y: ys[low], width: xs[high] - xs[low], height: ys[high] - ys[low])
        self.focus = focus
        let floor = minimumMeters / (40_075_016.686 * max(cos(Self.latitude(focus.midY) * .pi / 180), 0.01))
        let width = max(focus.width, floor) * zoomOut, height = max(focus.height, floor) * zoomOut
        let scale = min(frame.width / width, frame.height / height)
        let anchor = anchor ?? CGPoint(x: frame.midX, y: frame.midY)
        visible = CGRect(x: focus.midX - (anchor.x - canvas.minX) / scale, y: focus.midY - (anchor.y - canvas.minY) / scale,
                         width: canvas.width / scale, height: canvas.height / scale)
    }

    public var needsLoupe: Bool {
        let shown = rect(focus)
        return max(shown.width, shown.height) < Self.loupeThreshold
    }

    public var bounds: (minLatitude: Double, minLongitude: Double, maxLatitude: Double, maxLongitude: Double) {
        (Self.latitude(visible.maxY), Double(visible.minX - 0.5) * 360, Self.latitude(visible.minY), Double(visible.maxX - 0.5) * 360)
    }

    public func point(_ coordinate: GeoPoint) -> CGPoint {
        point(unit: Self.unit(coordinate))
    }

    public func point(unit: CGPoint) -> CGPoint {
        CGPoint(x: canvas.minX + (unit.x - visible.minX) / visible.width * canvas.width,
                y: canvas.minY + (unit.y - visible.minY) / visible.height * canvas.height)
    }

    public func rect(_ unit: CGRect) -> CGRect {
        let origin = point(unit: CGPoint(x: unit.minX, y: unit.minY)), end = point(unit: CGPoint(x: unit.maxX, y: unit.maxY))
        return CGRect(x: origin.x, y: origin.y, width: end.x - origin.x, height: end.y - origin.y)
    }

    public static func unit(_ coordinate: GeoPoint) -> CGPoint {
        let latitude = min(max(coordinate.latitude, -85), 85) * .pi / 180
        return CGPoint(x: coordinate.longitude / 360 + 0.5, y: 0.5 - log(tan(.pi / 4 + latitude / 2)) / (2 * .pi))
    }

    public static func latitude(_ y: CGFloat) -> Double {
        atan(sinh(.pi * (1 - 2 * Double(y)))) * 180 / .pi
    }
}

public enum ShareTrack {
    public static let homeRadius: Double = 1_000

    public static func lines(_ points: [TrackPoint], hiding zones: [PrivacyZone], trimming meters: Double) -> [[TrackPoint]] {
        var lines: [[TrackPoint]] = [], current: [TrackPoint] = []
        let flush = {
            if !current.isEmpty { lines.append(current) }
            current = []
        }
        for point in points {
            if zones.contains(where: { $0.contains(point.point) }) {
                flush()
                continue
            }
            if let last = current.last, last.segmentID != point.segmentID || point.at.timeIntervalSince(last.at) > LifetimeTrack.gap { flush() }
            current.append(point)
        }
        flush()
        return meters > 0 ? lines.compactMap { trim($0, meters: meters) } : lines
    }

    public static func privateZones(places: [FrequentPlace], zones: [PrivacyZone]) -> [PrivacyZone] {
        anchors(places).map { PrivacyZone(id: $0.id, name: $0.name ?? $0.kind.rawValue, center: $0.center, radius: homeRadius) } + zones
    }

    public static func awayCities(_ cities: [LifetimeCity], places: [FrequentPlace]) -> [LifetimeCity] {
        let homes = Set(anchors(places).compactMap { place in
            cities.indices.filter { cities[$0].center.meters(to: place.center) <= homeCityMeters }
                .min { cities[$0].center.meters(to: place.center) < cities[$1].center.meters(to: place.center) }
        })
        return cities.indices.filter { !homes.contains($0) }.map { cities[$0] }
    }

    private static let homeCityMeters: Double = 30_000

    private static func anchors(_ places: [FrequentPlace]) -> [FrequentPlace] {
        places.filter { $0.state != .dismissed && ($0.kind == .home || $0.kind == .work) }
    }

    public static func tripDays(_ points: [TrackPoint], days: [String: FootprintInsights.DayKind], timeZone: TimeZone) -> [TrackPoint] {
        points.filter { days[LocalClock.string($0.at, in: timeZone)] == .trip }
    }

    private static func trim(_ line: [TrackPoint], meters: Double) -> [TrackPoint]? {
        var travelled: [Double] = [0]
        for (from, to) in zip(line, line.dropFirst()) { travelled.append(travelled[travelled.count - 1] + from.point.meters(to: to.point)) }
        let total = travelled.last ?? 0
        let kept = zip(line, travelled).filter { $0.1 >= meters && $0.1 <= total - meters }.map(\.0)
        return kept.count > 1 ? kept : nil
    }
}

public struct ShareStampCandidate: Sendable {
    public var name: String
    public var at: Date
    public var coordinate: GeoPoint
    public var point: CGPoint

    public init(name: String, at: Date, coordinate: GeoPoint, point: CGPoint) {
        self.name = name
        self.at = at
        self.coordinate = coordinate
        self.point = point
    }
}

public struct ShareStamp: Hashable, Sendable {
    public var name: String
    public var at: Date
    public var center: CGPoint
    public var filled: Bool
}

public enum ShareStamps {
    public static func place(_ candidates: [ShareStampCandidate], within bounds: CGRect, hiding zones: [PrivacyZone], spacing: CGFloat = 54) -> [ShareStamp] {
        var seen = Set<String>(), kept: [ShareStamp] = []
        for candidate in candidates where seen.insert(candidate.name).inserted {
            guard bounds.contains(candidate.point), !zones.contains(where: { $0.contains(candidate.coordinate) }),
                  kept.allSatisfy({ hypot($0.center.x - candidate.point.x, $0.center.y - candidate.point.y) > spacing }) else { continue }
            kept.append(ShareStamp(name: candidate.name, at: candidate.at, center: candidate.point, filled: false))
        }
        if !kept.isEmpty { kept[kept.count - 1].filled = true }
        return kept
    }
}
