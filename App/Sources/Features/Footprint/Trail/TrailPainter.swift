import LedgerDomain
import UIKit

struct TrailStroke {
    var path: CGPath
    var color: UIColor
    var width: CGFloat = 0
    var dash: [NSNumber]?
    var filled = false
}

struct TrailFrame: Equatable {
    var style: TrailLineStyle = .solid
    var head: Double?
    var tailStart: Double?
    var showsRemaining = true
    var remaining: CGFloat = 0.18
    var end: Double?
    var focus: Range<Int>?
    var markers: [Int] = []
}

struct TrailPainter {
    let trip: TrailTrip
    let screen: [CGPoint]
    let frame: TrailFrame
    private var strokes: [TrailStroke] = []

    static let dayPalette: [UIColor] = [.kin, .accent, .iconInk, .iconGreen, .iconClay]
    private static let gradientSteps = 24

    init(trip: TrailTrip, screen: [CGPoint], frame: TrailFrame) {
        self.trip = trip
        self.screen = screen
        self.frame = frame
    }

    func paint() -> [TrailStroke] {
        var painter = self
        let last = Double(trip.points.count - 1)
        guard last > 0 else { return [] }
        if let head = frame.head {
            painter.jumps(upTo: frame.tailStart == nil ? head : last)
            if let tail = frame.tailStart {
                painter.draw(0, last, alpha: 0.16)
                let steps = 8
                for step in 0..<steps {
                    let from = tail + (head - tail) * Double(step) / Double(steps)
                    let to = tail + (head - tail) * Double(step + 1) / Double(steps)
                    painter.draw(from, to, alpha: 0.3 + 0.7 * Double(step + 1) / Double(steps))
                }
            } else {
                if frame.showsRemaining { painter.draw(head, frame.end ?? last, alpha: frame.remaining) }
                painter.draw(0, head, alpha: 1)
            }
            painter.head(head)
        } else {
            painter.jumps(upTo: last)
            if let focus = frame.focus {
                painter.draw(0, last, alpha: 0.18)
                painter.draw(Double(focus.lowerBound), Double(focus.upperBound - 1), alpha: 1)
            } else {
                painter.draw(0, last, alpha: 1)
            }
        }
        painter.markers()
        return painter.strokes
    }

    private func key(_ index: Int) -> Int {
        switch frame.style {
        case .byDay: trip.dayIndex(of: index)
        case .timeGradient: index * (Self.gradientSteps - 1) / max(1, trip.points.count - 1)
        case .precision: trip.points[index].source == .coarse ? 1 : 0
        case .solid, .glow, .dots: 0
        }
    }

    private func ink(_ key: Int) -> (color: UIColor, width: CGFloat, dash: [NSNumber]?) {
        switch frame.style {
        case .byDay: (Self.dayPalette[key % Self.dayPalette.count], 4, nil)
        case .timeGradient: (UIColor.kin.mixed(with: .accent, by: CGFloat(key) / CGFloat(Self.gradientSteps - 1)), 4, nil)
        case .precision: key == 1 ? (.kin, 3, [0.5, 6]) : (.kin, 4, nil)
        case .glow: (.kin, 3, nil)
        case .solid, .dots: (.kin, 4, nil)
        }
    }

    private func location(_ position: Double) -> CGPoint {
        let lower = Int(position.rounded(.down)), upper = min(lower + 1, screen.count - 1)
        let t = CGFloat(position - Double(lower))
        return CGPoint(x: screen[lower].x + (screen[upper].x - screen[lower].x) * t, y: screen[lower].y + (screen[upper].y - screen[lower].y) * t)
    }

    private mutating func draw(_ from: Double, _ to: Double, alpha: CGFloat) {
        guard to > from else { return }
        if frame.style == .dots { return dots(from, to, alpha: alpha) }
        for segment in trip.segments {
            let start = max(from, Double(segment.lowerBound)), end = min(to, Double(segment.upperBound - 1))
            guard end > start else { continue }
            var run: [CGPoint] = [location(start)]
            var runKey = key(Int(start.rounded(.down)))
            var index = Int(start.rounded(.down)) + 1
            while Double(index) < end {
                let next = key(index)
                run.append(screen[index])
                if next != runKey {
                    line(run, key: runKey, alpha: alpha)
                    run = [screen[index]]
                    runKey = next
                }
                index += 1
            }
            run.append(location(end))
            line(run, key: runKey, alpha: alpha)
        }
    }

    private mutating func line(_ points: [CGPoint], key: Int, alpha: CGFloat) {
        guard points.count > 1 else { return }
        let path = CGMutablePath()
        path.addLines(between: points)
        let ink = ink(key)
        if frame.style == .glow {
            strokes.append(TrailStroke(path: path, color: ink.color.withAlphaComponent(0.22 * alpha), width: 13))
        }
        strokes.append(TrailStroke(path: path, color: ink.color.withAlphaComponent(alpha), width: ink.width, dash: ink.dash))
    }

    private mutating func dots(_ from: Double, _ to: Double, alpha: CGFloat) {
        let first = Int(from.rounded(.up)), last = Int(to.rounded(.down))
        guard first <= last else { return }
        let path = CGMutablePath()
        var previous: CGPoint?
        for index in first...last {
            let point = screen[index]
            if let previous, hypot(point.x - previous.x, point.y - previous.y) < 4 { continue }
            let radius: CGFloat = trip.points[index].source == .visit ? 4 : 2.4
            path.addEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
            previous = point
        }
        strokes.append(TrailStroke(path: path, color: UIColor.kin.withAlphaComponent(0.75 * alpha), filled: true))
    }

    private mutating func jumps(upTo position: Double) {
        for (previous, next) in zip(trip.segments, trip.segments.dropFirst()) where Double(next.lowerBound) <= position {
            let a = screen[previous.upperBound - 1], b = screen[next.lowerBound]
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 2 else { continue }
            let control = CGPoint(x: (a.x + b.x) / 2 - (b.y - a.y) * 0.2, y: (a.y + b.y) / 2 + (b.x - a.x) * 0.2)
            let path = CGMutablePath()
            path.move(to: a)
            path.addQuadCurve(to: b, control: control)
            strokes.append(TrailStroke(path: path, color: UIColor.secondaryLabel.withAlphaComponent(0.7), width: 2, dash: [4, 5]))
        }
    }

    private mutating func head(_ position: Double) {
        let point = location(position)
        func circle(_ radius: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2), transform: nil) }
        strokes.append(TrailStroke(path: circle(15), color: UIColor.accent.withAlphaComponent(0.18), filled: true))
        strokes.append(TrailStroke(path: circle(8), color: .cardBackground, filled: true))
        strokes.append(TrailStroke(path: circle(5.5), color: .accent, filled: true))
    }

    private mutating func markers() {
        for index in frame.markers where screen.indices.contains(index) {
            let point = screen[index]
            let path = CGPath(ellipseIn: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10), transform: nil)
            strokes.append(TrailStroke(path: path, color: .cardBackground, filled: true))
            strokes.append(TrailStroke(path: path, color: .kin, width: 2.4))
        }
    }
}

private extension UIColor {
    func mixed(with other: UIColor, by fraction: CGFloat) -> UIColor {
        UIColor { traits in
            var (r1, g1, b1, a1, r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0, 0, 0, 0, 0)
            self.resolvedColor(with: traits).getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
            other.resolvedColor(with: traits).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
            return UIColor(red: r1 + (r2 - r1) * fraction, green: g1 + (g2 - g1) * fraction, blue: b1 + (b2 - b1) * fraction, alpha: a1 + (a2 - a1) * fraction)
        }
    }
}
