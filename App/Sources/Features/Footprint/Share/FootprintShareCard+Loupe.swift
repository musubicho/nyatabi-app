import LedgerDomain
import UIKit

extension FootprintShareCard {
    func drawLoupe(_ ink: RecapInk, around focus: CGRect) {
        let accent = ink.color(.accent)
        let target = CGPoint(x: focus.midX, y: focus.midY)
        let marker = max(max(focus.width, focus.height) / 2 + 5, 7)
        let radius: CGFloat = story ? 95 : 72
        let center = CGPoint(x: mapFrame.midX, y: mapFrame.minY + radius)
        let disc = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

        let ring = UIBezierPath(ovalIn: CGRect(x: target.x - marker, y: target.y - marker, width: marker * 2, height: marker * 2))
        ink.fill(ring, accent.withAlphaComponent(0.15))
        ring.lineWidth = 1.5
        accent.setStroke()
        ring.stroke()

        let angle = atan2(center.y - target.y, center.x - target.x)
        let leader = UIBezierPath()
        leader.move(to: CGPoint(x: target.x + cos(angle) * marker, y: target.y + sin(angle) * marker))
        leader.addLine(to: CGPoint(x: center.x - cos(angle) * radius, y: center.y - sin(angle) * radius))
        leader.lineWidth = 1
        leader.setLineDash([3, 4], count: 2, phase: 0)
        accent.withAlphaComponent(0.6).setStroke()
        leader.stroke()

        let outline = UIBezierPath(ovalIn: disc)
        ink.fill(outline, .pageBackground, shadow: 14, shadowOpacity: 0.14)
        ink.context.saveGState()
        outline.addClip()
        let grid = UIBezierPath()
        for offset in stride(from: CGFloat(0), through: radius * 2, by: 16) {
            grid.move(to: CGPoint(x: disc.minX + offset, y: disc.minY))
            grid.addLine(to: CGPoint(x: disc.minX + offset, y: disc.maxY))
            grid.move(to: CGPoint(x: disc.minX, y: disc.minY + offset))
            grid.addLine(to: CGPoint(x: disc.maxX, y: disc.minY + offset))
        }
        grid.lineWidth = 0.5
        ink.color(Self.hairline).setStroke()
        grid.stroke()
        let inner = disc.insetBy(dx: radius * 0.3, dy: radius * 0.3)
        drawTrail(ink, projection: ShareProjection(coordinates: lines.flatMap { $0 }, frame: inner, canvas: disc, minimumMeters: 500))
        ink.context.restoreGState()
        outline.lineWidth = 2
        accent.setStroke()
        outline.stroke()
    }
}
