import LedgerDomain
import UIKit

extension FootprintShareCard {
    func drawCoastline(_ ink: RecapInk, projection: ShareProjection) {
        let size = canvas
        ink.card(CGRect(origin: .zero, size: size), radius: 0, color: Self.sea)
        let hatch = UIBezierPath()
        for y in stride(from: CGFloat(3), through: size.height, by: 6) {
            hatch.move(to: CGPoint(x: 0, y: y))
            hatch.addLine(to: CGPoint(x: size.width, y: y))
        }
        hatch.lineWidth = 0.5
        ink.color(Self.seaLine).setStroke()
        hatch.stroke()
        let shapes = visibleShapes(projection)
        let land = path(shapes, .land, projection: projection, closed: true)
        land.usesEvenOddFillRule = true
        ink.color(.pageBackground).setFill()
        land.fill()
        stroke(land, Self.shore, width: 0.9, ink: ink)
        drawWater(ink, shapes: shapes, projection: projection)
        drawCompass(ink, at: CGPoint(x: size.width - 26, y: 30))
    }

    func drawDots(_ ink: RecapInk, projection: ShareProjection) {
        let size = canvas
        ink.card(CGRect(origin: .zero, size: size), radius: 0, color: .pageBackground)
        let land = path(visibleShapes(projection), .land, projection: projection, closed: true, wobbles: false)
        let step: CGFloat = 8
        var visited: [Int: [CGPoint]] = [:]
        let bucket = { (point: CGPoint) in Int(point.x / 24) * 10_000 + Int(point.y / 24) }
        for coordinate in lines.joined().enumerated().filter({ $0.offset.isMultiple(of: 4) }).map(\.element) + scene.visited {
            let point = projection.point(coordinate)
            visited[bucket(point), default: []].append(point)
        }
        let near = { (point: CGPoint) -> CGFloat in
            var best = CGFloat.greatestFiniteMagnitude
            for dx in -1...1 {
                for dy in -1...1 {
                    let key = bucket(CGPoint(x: point.x + CGFloat(dx) * 24, y: point.y + CGFloat(dy) * 24))
                    for other in visited[key] ?? [] { best = min(best, hypot(other.x - point.x, other.y - point.y)) }
                }
            }
            return best
        }
        let accent = ink.color(.accent), faint = ink.color(RecapInk.ink).withAlphaComponent(0.2)
        for row in 0...Int(size.height / step) {
            let y = CGFloat(row) * step + step / 2
            for column in 0...Int(size.width / step) {
                let x = CGFloat(column) * step + (row.isMultiple(of: 2) ? step / 2 : step)
                let point = CGPoint(x: x, y: y)
                guard land.contains(point) else { continue }
                let distance = near(point)
                let radius: CGFloat = distance < 12 ? 3.2 : distance < 26 ? 2.6 : 2
                (distance < 12 ? accent : distance < 26 ? accent.withAlphaComponent(0.55) : faint).setFill()
                UIBezierPath(ovalIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)).fill()
            }
        }
    }

    func drawWater(_ ink: RecapInk, shapes: [ShareMapShape], projection: ShareProjection) {
        let lakes = path(shapes, .lake, projection: projection, closed: true)
        ink.color(Self.sea).setFill()
        lakes.fill()
        stroke(lakes, Self.shore, width: 0.6, ink: ink)
        stroke(path(shapes, .river, projection: projection, closed: false), Self.river, width: 1.1, ink: ink)
    }

    func visibleShapes(_ projection: ShareProjection) -> [ShareMapShape] {
        let bounds = projection.bounds
        return ShareMapAssets.shapes.filter {
            $0.overlaps(minLatitude: bounds.minLatitude, minLongitude: bounds.minLongitude, maxLatitude: bounds.maxLatitude, maxLongitude: bounds.maxLongitude)
        }
    }

    func path(_ shapes: [ShareMapShape], _ layer: ShareMapShape.Layer, projection: ShareProjection, closed: Bool, wobbles: Bool = true) -> UIBezierPath {
        let path = UIBezierPath()
        for shape in shapes where shape.layer == layer {
            var last: CGPoint?
            for (index, point) in shape.points.enumerated() {
                let projected = projection.point(GeoPoint(latitude: Double(point.y), longitude: Double(point.x)))
                let drawn = wobbles ? Self.wobble(projected) : projected
                if index == 0 {
                    path.move(to: drawn)
                } else if let last, hypot(drawn.x - last.x, drawn.y - last.y) < 0.6, index < shape.points.count - 1 {
                    continue
                } else {
                    path.addLine(to: drawn)
                }
                last = drawn
            }
            if closed { path.close() }
        }
        path.usesEvenOddFillRule = true
        return path
    }

    func stroke(_ path: UIBezierPath, _ color: UIColor, width: CGFloat, dash: [CGFloat] = [], ink: RecapInk) {
        path.lineWidth = width
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        path.setLineDash(dash, count: dash.count, phase: 0)
        ink.color(color).setStroke()
        path.stroke()
    }

    private func drawCompass(_ ink: RecapInk, at center: CGPoint) {
        let outline = UIBezierPath()
        outline.move(to: CGPoint(x: center.x, y: center.y - 12))
        outline.addLine(to: CGPoint(x: center.x + 6, y: center.y + 10))
        outline.addLine(to: CGPoint(x: center.x, y: center.y + 5))
        outline.addLine(to: CGPoint(x: center.x - 6, y: center.y + 10))
        outline.close()
        stroke(outline, Self.shore, width: 1.2, ink: ink)
        let half = UIBezierPath()
        half.move(to: CGPoint(x: center.x, y: center.y - 12))
        half.addLine(to: CGPoint(x: center.x, y: center.y + 5))
        half.addLine(to: CGPoint(x: center.x - 6, y: center.y + 10))
        half.close()
        ink.color(Self.shore).setFill()
        half.fill()
        let font = RecapInk.font(8, .bold), north = String(localized: "N", comment: "Compass north")
        ink.text(north, font, Self.shore, at: CGPoint(x: center.x - ink.measure(north, font).width / 2, y: center.y + 12))
    }

    private static func wobble(_ point: CGPoint) -> CGPoint {
        let dx = sin(point.x * 0.11 + point.y * 0.07) + 0.5 * sin(point.y * 0.23 - point.x * 0.05)
        let dy = cos(point.y * 0.09 - point.x * 0.06) + 0.5 * cos(point.x * 0.19 + point.y * 0.04)
        return CGPoint(x: point.x + dx * 0.8, y: point.y + dy * 0.8)
    }
}
