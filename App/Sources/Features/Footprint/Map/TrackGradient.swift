import LedgerDomain
import MapKit
import UIKit

struct TrackSample {
    var latitude: Double
    var longitude: Double
    var at: Date

    init(latitude: Double, longitude: Double, at: Date) {
        self.latitude = latitude
        self.longitude = longitude
        self.at = at
    }

    init(_ point: TrackPoint) {
        self.init(latitude: point.latitude, longitude: point.longitude, at: point.at)
    }

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

enum TrackColoring {
    case clock(TimeZone)
    case span(DateInterval)

    func color(_ date: Date) -> UIColor {
        switch self {
        case .clock(let zone): TrackPalette.clock(date, in: zone)
        case .span(let interval):
            TrackPalette.span(interval.duration > 0 ? date.timeIntervalSince(interval.start) / interval.duration : 0)
        }
    }
}

class TimedTrackLine: MKPolyline {
    private(set) var times: [Date] = []
    var coloring = TrackColoring.clock(.current)

    convenience init(samples: [TrackSample], coloring: TrackColoring) {
        let coordinates = samples.map(\.coordinate)
        self.init(coordinates: coordinates, count: coordinates.count)
        times = samples.map(\.at)
        self.coloring = coloring
    }
}

enum TrackSmoothing {
    // Spans longer than maxSpan (gaps, jumps) stay straight so a missing stretch is never drawn as an invented curve.
    static func smooth(_ samples: [TrackSample], tolerance: Double = 4, step: Double = 5, maxSpan: Double = 300) -> [TrackSample] {
        guard samples.count > 2 else { return samples }
        let geo = samples.map { GeoPoint(latitude: $0.latitude, longitude: $0.longitude) }
        let kept = LifetimeTrack.kept(geo, tolerance: tolerance).map { samples[$0] }
        guard kept.count > 2, let origin = kept.first else { return kept }
        let scale = cos(origin.latitude * .pi / 180) * metersPerDegree
        let flat = kept.map { SIMD2(($0.longitude - origin.longitude) * scale, ($0.latitude - origin.latitude) * metersPerDegree) }
        func length(_ index: Int) -> Double { distance(flat[index], flat[index + 1]) }
        var result = [kept[0]]
        for index in 0..<(kept.count - 1) {
            let span = length(index)
            let pieces = min(8, Int(span / step))
            guard span <= maxSpan, pieces > 1 else { result.append(kept[index + 1]); continue }
            let p1 = flat[index], p2 = flat[index + 1]
            let p0 = index > 0 && length(index - 1) <= maxSpan ? flat[index - 1] : p1 * 2 - p2
            let p3 = index + 2 < flat.count && length(index + 1) <= maxSpan ? flat[index + 2] : p2 * 2 - p1
            let start = kept[index].at, end = kept[index + 1].at
            for piece in 1..<pieces {
                let fraction = Double(piece) / Double(pieces)
                let point = catmullRom(p0, p1, p2, p3, fraction)
                result.append(TrackSample(latitude: origin.latitude + point.y / metersPerDegree, longitude: origin.longitude + point.x / scale,
                                          at: start.addingTimeInterval(end.timeIntervalSince(start) * fraction)))
            }
            result.append(kept[index + 1])
        }
        return result
    }

    private static let metersPerDegree = 111_195.0

    private static func distance(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let delta = b - a
        return (delta * delta).sum().squareRoot()
    }

    // Centripetal (alpha 0.5): never forms cusps or loops inside a segment.
    private static func catmullRom(_ p0: SIMD2<Double>, _ p1: SIMD2<Double>, _ p2: SIMD2<Double>, _ p3: SIMD2<Double>, _ fraction: Double) -> SIMD2<Double> {
        let t0 = 0.0
        let t1 = t0 + max(distance(p0, p1).squareRoot(), 1e-4)
        let t2 = t1 + max(distance(p1, p2).squareRoot(), 1e-4)
        let t3 = t2 + max(distance(p2, p3).squareRoot(), 1e-4)
        let t = t1 + (t2 - t1) * fraction
        let a1 = p0 * ((t1 - t) / (t1 - t0)) + p1 * ((t - t0) / (t1 - t0))
        let a2 = p1 * ((t2 - t) / (t2 - t1)) + p2 * ((t - t1) / (t2 - t1))
        let a3 = p2 * ((t3 - t) / (t3 - t2)) + p3 * ((t - t2) / (t3 - t2))
        let b1 = a1 * ((t2 - t) / (t2 - t0)) + a2 * ((t - t0) / (t2 - t0))
        let b2 = a2 * ((t3 - t) / (t3 - t1)) + a3 * ((t - t1) / (t3 - t1))
        return b1 * ((t2 - t) / (t2 - t1)) + b2 * ((t - t1) / (t2 - t1))
    }
}

enum TrackPalette {
    static let night = UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: 0x8E9BFF) : UIColor(rgb: 0x3E4C8A) }
    static let evening = UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: 0xE07BC4) : UIColor(rgb: 0x8A3A73) }

    static var stops: [(hour: Double, color: UIColor)] {
        [(0, night), (5, night), (8, .kin), (14, .accent), (19, evening), (22, night), (24, night)]
    }

    static func hour(_ date: Date, in zone: TimeZone) -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60 + Double(parts.second ?? 0) / 3_600
    }

    static func clock(_ date: Date, in zone: TimeZone) -> UIColor {
        color(atHour: hour(date, in: zone))
    }

    static func color(atHour hour: Double) -> UIColor {
        let stops = stops
        let hour = min(max(hour, 0), 24)
        guard let upper = stops.firstIndex(where: { $0.hour >= hour }), upper > 0 else { return stops[0].color }
        let low = stops[upper - 1], high = stops[upper]
        return blend(low.color, high.color, (hour - low.hour) / (high.hour - low.hour))
    }

    static func span(_ fraction: Double) -> UIColor {
        color(atHour: 7 + min(max(fraction, 0), 1) * 15)
    }

    private static func blend(_ from: UIColor, _ to: UIColor, _ fraction: Double) -> UIColor {
        UIColor { traits in
            var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
            var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
            from.resolvedColor(with: traits).getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
            to.resolvedColor(with: traits).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
            let f = CGFloat(fraction)
            return UIColor(red: r1 + (r2 - r1) * f, green: g1 + (g2 - g1) * f, blue: b1 + (b2 - b1) * f, alpha: a1 + (a2 - a1) * f)
        }
    }
}

enum TrackGradient {
    // MapKit places gradient locations by distance along the line, not by vertex index.
    static func renderer(for line: TimedTrackLine, width: CGFloat) -> MKGradientPolylineRenderer {
        let color = line.coloring.color
        let renderer = MKGradientPolylineRenderer(polyline: line)
        renderer.lineWidth = width
        renderer.lineCap = .round
        renderer.lineJoin = .round
        let times = line.times, count = line.pointCount
        guard count > 1, times.count == count else {
            renderer.strokeColor = times.first.map(color) ?? .accent
            return renderer
        }
        let points = line.points()
        var along = [0.0]
        along.reserveCapacity(count)
        for index in 1..<count { along.append(along[index - 1] + points[index - 1].distance(to: points[index])) }
        guard let total = along.last, total > 0 else {
            renderer.strokeColor = color(times[0])
            return renderer
        }
        let stride = max(1, count / 96)
        var indices = Array(Swift.stride(from: 0, to: count - 1, by: stride))
        indices.append(count - 1)
        renderer.setColors(indices.map { color(times[$0]) }, locations: indices.map { CGFloat(along[$0] / total) })
        return renderer
    }
}

private extension UIColor {
    convenience init(rgb: Int) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}
