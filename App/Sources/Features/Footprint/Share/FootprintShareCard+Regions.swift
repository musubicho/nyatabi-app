import LedgerDomain
import UIKit

extension FootprintShareCard {
    func drawRegionsCard(_ ink: RecapInk, country: String) {
        let regions = ShareMapAssets.regions(for: country)
        ink.card(CGRect(origin: .zero, size: canvas), radius: 0, color: Self.regionSea)
        let frame = CGRect(x: 24, y: story ? 150 : 96, width: canvas.width - 48, height: cardRect.minY - 24 - (story ? 150 : 96))
        let projection = ShareProjection(coordinates: regions.flatMap { $0.rings.joined() }, frame: frame, canvas: CGRect(origin: .zero, size: canvas),
                                         minimumMeters: 0, trim: 0)
        let neighbors = path(visibleShapes(projection), .land, projection: projection, closed: true, wobbles: false)
        ink.color(.pageBackground).withAlphaComponent(0.6).setFill()
        neighbors.fill()
        let levels = ShareRegions.levels(regions, points: scene.points, timeZone: scene.timeZone)
        let accent = ink.color(.accent)
        for region in regions {
            let shape = UIBezierPath()
            for ring in region.rings {
                guard let first = ring.first else { continue }
                shape.move(to: projection.point(first))
                ring.dropFirst().forEach { shape.addLine(to: projection.point($0)) }
                shape.close()
            }
            shape.usesEvenOddFillRule = true
            switch levels[region.id] {
            case .week: accent.setFill()
            case .visited: accent.withAlphaComponent(0.5).setFill()
            case nil: ink.color(.cardBackground).setFill()
            }
            shape.fill()
            stroke(shape, Self.regionLine, width: 0.6, ink: ink)
        }
        drawTally(ink, visited: levels.count, total: regions.count)
        let name = Locale.current.localizedString(forRegionCode: country) ?? country
        drawCard(ink, title: String(localized: "My \(name)"), detail: String(localized: "\(levels.count) of \(regions.count) visited"))
        drawFootnotes(ink, attribution: nil)
    }

    private func drawTally(_ ink: RecapInk, visited: Int, total: Int) {
        let origin = CGPoint(x: 24, y: story ? 40 : 24)
        ink.text(String(localized: "Regions").uppercased(), RecapInk.font(11, .bold), .kin, at: origin, kern: 2)
        let count = RecapInk.font(42, .heavy), rest = RecapInk.font(18, .bold)
        let size = ink.text(visited.formatted(), count, RecapInk.ink, at: CGPoint(x: origin.x, y: origin.y + 14))
        ink.text("/ \(total.formatted())", rest, RecapInk.secondary, at: CGPoint(x: origin.x + size.width + 6, y: origin.y + 14 + count.lineHeight - rest.lineHeight - 4))
        let legend = RecapInk.font(10, .medium, rounded: false)
        let rows: [(UIColor, String)] = [(ink.color(.accent), String(localized: "A week or more")),
                                         (ink.color(.accent).withAlphaComponent(0.5), String(localized: "Visited"))]
        for (index, row) in rows.enumerated() {
            let y = origin.y + 14 + count.lineHeight + 6 + CGFloat(index) * 16
            ink.card(CGRect(x: origin.x, y: y + 2, width: 10, height: 10), radius: 3, color: row.0)
            ink.text(row.1, legend, RecapInk.secondary, at: CGPoint(x: origin.x + 16, y: y))
        }
    }
}
