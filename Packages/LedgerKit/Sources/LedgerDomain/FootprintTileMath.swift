import CoreGraphics
import Foundation

public enum FootprintTileMath {
    public static func pixel(_ point: GeoPoint, zoom: Int, x: Int, y: Int, size: CGFloat) -> CGPoint {
        let unit = ShareProjection.unit(point), scale = CGFloat(1 << zoom) * size
        return CGPoint(x: unit.x * scale - CGFloat(x) * size, y: unit.y * scale - CGFloat(y) * size)
    }

    public static func bounds(zoom: Int, x: Int, y: Int) -> (minLatitude: Double, minLongitude: Double, maxLatitude: Double, maxLongitude: Double) {
        let count = Double(1 << zoom)
        return (ShareProjection.latitude(CGFloat(Double(y + 1) / count)), Double(x) / count * 360 - 180,
                ShareProjection.latitude(CGFloat(Double(y) / count)), Double(x + 1) / count * 360 - 180)
    }

    public static func zoom(longitudeDelta: Double, width: Double) -> Double {
        log2(360 / max(longitudeDelta, 1e-9) * width / 256)
    }

    public static func alpha(zoom: Double, stops: [(zoom: Double, alpha: Double)]) -> Double {
        guard let first = stops.first, let last = stops.last else { return 1 }
        if zoom <= first.zoom { return first.alpha }
        if zoom >= last.zoom { return last.alpha }
        for (low, high) in zip(stops, stops.dropFirst()) where zoom <= high.zoom {
            return low.alpha + (high.alpha - low.alpha) * (zoom - low.zoom) / (high.zoom - low.zoom)
        }
        return last.alpha
    }

    public static func deepestZoom(showing alpha: Double, stops: [(zoom: Double, alpha: Double)]) -> Double {
        stops.filter { $0.alpha >= alpha }.map(\.zoom).max() ?? stops.first?.zoom ?? 0
    }

    public static func contourInterval(zoom: Int) -> Double {
        switch zoom {
        case ...8: 200
        case 9...10: 100
        case 11...12: 50
        default: 20
        }
    }

    public static func dots(zoom: Int, x: Int, y: Int, size: CGFloat, spacing: CGFloat) -> [CGPoint] {
        let originX = CGFloat(x) * size, originY = CGFloat(y) * size
        let first = { (origin: CGFloat) in (origin / spacing).rounded(.down) * spacing + spacing / 2 - origin }
        var points: [CGPoint] = []
        for row in stride(from: first(originY), to: size, by: spacing) where row >= 0 {
            for column in stride(from: first(originX), to: size, by: spacing) where column >= 0 {
                points.append(CGPoint(x: column, y: row))
            }
        }
        return points
    }
}
