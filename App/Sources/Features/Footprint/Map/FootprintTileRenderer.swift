import LedgerDomain
import UIKit

struct FootprintTilePalette: Sendable {
    let sea: UIColor
    let land: UIColor
    let shore: UIColor
    let river: UIColor
    let ink: UIColor
    let contour: UIColor
    let border: UIColor

    static func make(dark: Bool) -> FootprintTilePalette {
        dark
            ? FootprintTilePalette(sea: shareColor(0x0D1517), land: shareColor(0x242426), shore: shareColor(0x7A746C), river: shareColor(0x3D5953),
                                   ink: shareColor(0xEFE4D7), contour: shareColor(0xE0A526), border: shareColor(0x4A4540))
            : FootprintTilePalette(sea: FootprintShareCard.sea, land: shareColor(0xF7F1EA), shore: FootprintShareCard.shore, river: FootprintShareCard.river,
                                   ink: shareColor(0x453D35), contour: shareColor(0x8A6200), border: FootprintShareCard.regionLine)
    }
}

enum FootprintTileRenderer {
    static let size: CGFloat = 256

    private struct Shape: Sendable {
        var layer: ShareMapShape.Layer
        var minLatitude: Double
        var minLongitude: Double
        var maxLatitude: Double
        var maxLongitude: Double
        var units: [CGPoint]
    }

    private static let shapes: [Shape] = ShareMapAssets.shapes.map { shape in
        Shape(layer: shape.layer, minLatitude: Double(shape.minLatitude), minLongitude: Double(shape.minLongitude),
              maxLatitude: Double(shape.maxLatitude), maxLongitude: Double(shape.maxLongitude),
              units: shape.points.map { ShareProjection.unit(GeoPoint(latitude: Double($0.y), longitude: Double($0.x))) })
    }

    private static let regionRings: [[CGPoint]] = ShareMapAssets.japan.flatMap(\.rings).map { $0.map(ShareProjection.unit) }

    static func png(style: FootprintMapStyle, zoom: Int, x: Int, y: Int, scale: CGFloat, dark: Bool, terrain: [Double]?) -> Data? {
        let palette = FootprintTilePalette.make(dark: dark)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { context in
            let place = { (unit: CGPoint) in
                let count = CGFloat(1 << zoom) * size
                return CGPoint(x: unit.x * count - CGFloat(x) * size, y: unit.y * count - CGFloat(y) * size)
            }
            palette.sea.setFill()
            context.fill(CGRect(x: 0, y: 0, width: size, height: size))
            let visible = visibleShapes(zoom: zoom, x: x, y: y)
            let land = path(visible, .land, place: place, closed: true)
            palette.land.setFill()
            land.fill()
            if let terrain, style == .contours { drawContours(terrain, zoom: zoom, palette: palette, clip: land) }
            drawDots(style: style, zoom: zoom, x: x, y: y, land: land, palette: palette)
            if style == .regions, zoom >= 4 { stroke(regions(place: place), palette.border, width: 0.8) }
            stroke(land, palette.shore, width: zoom < 4 ? 0.5 : 0.8)
            let lakes = path(visible, .lake, place: place, closed: true)
            palette.sea.setFill()
            lakes.fill()
            stroke(lakes, palette.shore, width: 0.5)
            if zoom >= 4 { stroke(path(visible, .river, place: place, closed: false), palette.river, width: zoom < 7 ? 0.6 : 1) }
        }
        return image.pngData()
    }

    private static func visibleShapes(zoom: Int, x: Int, y: Int) -> [Shape] {
        let bounds = FootprintTileMath.bounds(zoom: zoom, x: x, y: y)
        let pad = (bounds.maxLongitude - bounds.minLongitude) * 0.05
        return shapes.filter {
            $0.maxLatitude >= bounds.minLatitude - pad && $0.minLatitude <= bounds.maxLatitude + pad
                && $0.maxLongitude >= bounds.minLongitude - pad && $0.minLongitude <= bounds.maxLongitude + pad
        }
    }

    private static func path(_ shapes: [Shape], _ layer: ShareMapShape.Layer, place: (CGPoint) -> CGPoint, closed: Bool) -> UIBezierPath {
        let path = UIBezierPath()
        let frame = CGRect(x: 0, y: 0, width: size, height: size).insetBy(dx: -size, dy: -size)
        for shape in shapes where shape.layer == layer {
            var last: CGPoint?
            var started = false
            for (index, unit) in shape.units.enumerated() {
                let point = place(unit)
                let isLast = index == shape.units.count - 1
                if !started {
                    path.move(to: point)
                    started = true
                } else if let last, hypot(point.x - last.x, point.y - last.y) < 0.7, !isLast {
                    continue
                } else if let last, !frame.contains(point), !frame.contains(last), !isLast, closed == false {
                    path.move(to: point)
                } else {
                    path.addLine(to: point)
                }
                last = point
            }
            if closed { path.close() }
        }
        path.usesEvenOddFillRule = true
        return path
    }

    private static func regions(place: (CGPoint) -> CGPoint) -> UIBezierPath {
        let path = UIBezierPath()
        for ring in regionRings {
            guard let first = ring.first else { continue }
            path.move(to: place(first))
            ring.dropFirst().forEach { path.addLine(to: place($0)) }
            path.close()
        }
        return path
    }

    private static func drawDots(style: FootprintMapStyle, zoom: Int, x: Int, y: Int, land: UIBezierPath, palette: FootprintTilePalette) {
        let strong = style == .dots
        let spacing: CGFloat = strong ? 9 : 7, radius: CGFloat = strong ? 1.6 : 0.8
        palette.ink.withAlphaComponent(strong ? 0.26 : 0.09).setFill()
        let dots = UIBezierPath()
        for point in FootprintTileMath.dots(zoom: zoom, x: x, y: y, size: size, spacing: spacing) {
            dots.append(UIBezierPath(ovalIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)))
        }
        UIGraphicsGetCurrentContext()?.saveGState()
        land.addClip()
        dots.fill()
        UIGraphicsGetCurrentContext()?.restoreGState()
    }

    private static func drawContours(_ terrain: [Double], zoom: Int, palette: FootprintTilePalette, clip: UIBezierPath) {
        let interval = FootprintTileMath.contourInterval(zoom: zoom)
        let grid = terrain.map { max(0, $0) }
        guard let low = grid.min(), let high = grid.max(), high - low >= interval else { return }
        UIGraphicsGetCurrentContext()?.saveGState()
        clip.addClip()
        let levels = stride(from: (low / interval).rounded(.up) * interval, through: high, by: interval).filter { $0 > 0 }
        for (level, lines) in zip(levels, ContourTracer.lines(grid, width: 256, height: 256, levels: levels)) {
            let path = UIBezierPath()
            for line in lines {
                guard let first = line.first else { continue }
                path.move(to: CGPoint(x: first.x + 0.5, y: first.y + 0.5))
                line.dropFirst().forEach { path.addLine(to: CGPoint(x: $0.x + 0.5, y: $0.y + 0.5)) }
            }
            let strong = Int((level / interval).rounded()).isMultiple(of: 5)
            stroke(path, palette.contour.withAlphaComponent(strong ? 0.55 : 0.28), width: strong ? 0.9 : 0.5)
        }
        UIGraphicsGetCurrentContext()?.restoreGState()
    }

    private static func stroke(_ path: UIBezierPath, _ color: UIColor, width: CGFloat) {
        path.lineWidth = width
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        color.setStroke()
        path.stroke()
    }
}
