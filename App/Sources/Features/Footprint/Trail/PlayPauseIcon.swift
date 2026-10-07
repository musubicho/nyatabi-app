import SwiftUI

struct PlayPauseIcon: View {
    var playing: Bool

    var body: some View {
        let shape = PlayPauseShape(progress: playing ? 1 : 0)
        shape
            .fill(.foreground)
            .overlay(shape.stroke(.foreground, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round)))
            .animation(.spring(duration: 0.35, bounce: 0.2), value: playing)
            .accessibilityHidden(true)
    }
}

// The play triangle is split into two quads so each one can morph into a pause bar vertex by vertex.
struct PlayPauseShape: Shape {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let play: [[CGPoint]] = [
            [CGPoint(x: 0.08 * w, y: 0), CGPoint(x: 0.54 * w, y: 0.25 * h), CGPoint(x: 0.54 * w, y: 0.75 * h), CGPoint(x: 0.08 * w, y: h)],
            [CGPoint(x: 0.54 * w, y: 0.25 * h), CGPoint(x: w, y: 0.5 * h), CGPoint(x: w, y: 0.5 * h), CGPoint(x: 0.54 * w, y: 0.75 * h)],
        ]
        let pause: [[CGPoint]] = [
            [CGPoint(x: 0.06 * w, y: 0.02 * h), CGPoint(x: 0.38 * w, y: 0.02 * h), CGPoint(x: 0.38 * w, y: 0.98 * h), CGPoint(x: 0.06 * w, y: 0.98 * h)],
            [CGPoint(x: 0.62 * w, y: 0.02 * h), CGPoint(x: 0.94 * w, y: 0.02 * h), CGPoint(x: 0.94 * w, y: 0.98 * h), CGPoint(x: 0.62 * w, y: 0.98 * h)],
        ]
        var path = Path()
        for (from, to) in zip(play, pause) {
            let points = zip(from, to).map { a, b in
                CGPoint(x: rect.minX + a.x + (b.x - a.x) * progress, y: rect.minY + a.y + (b.y - a.y) * progress)
            }
            path.addLines(points)
            path.closeSubpath()
        }
        return path
    }
}
