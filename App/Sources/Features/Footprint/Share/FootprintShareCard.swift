import LedgerDomain
import UIKit

enum FootprintShareBase: String, CaseIterable, Identifiable, Sendable {
    case coastline, contours, dots, regions

    var id: String { rawValue }
    var isPro: Bool { self != .coastline }

    var symbol: String {
        switch self {
        case .coastline: "water.waves"
        case .contours: "mountain.2"
        case .dots: "circle.grid.3x3"
        case .regions: "square.split.2x2"
        }
    }

    var title: String {
        switch self {
        case .coastline: String(localized: "Coastline")
        case .contours: String(localized: "Contours")
        case .dots: String(localized: "Dots")
        case .regions: String(localized: "Regions")
        }
    }
}

enum FootprintShareAspect: String, CaseIterable, Identifiable, Sendable {
    case story, post

    var id: String { rawValue }
    var canvas: CGSize { self == .story ? CGSize(width: 360, height: 640) : CGSize(width: 360, height: 450) }
    var title: String { self == .story ? String(localized: "Story 9:16") : String(localized: "Post 4:5") }
}

struct FootprintShareOptions: Hashable, Sendable {
    var base = FootprintShareBase.coastline
    var aspect = FootprintShareAspect.story
    var hidePrivate = true
    var trimEnds = true
    var credit = true
    var zoomOut: Double = 1
}

struct FootprintShareCard: Sendable {
    static let sea = shareColor(0xE3E9E4)
    static let seaLine = shareColor(0xCAD6CF)
    static let shore = shareColor(0x6F6861)
    static let river = shareColor(0x9FB5AD)
    static let hairline = shareColor(0xEDE4D9)
    static let regionLine = shareColor(0xD9CFC2)
    static let regionSea = shareColor(0xE7EEEC)
    static let trimMeters: Double = 300
    static let jumpMeters: Double = 50_000

    let scene: FootprintShareScene
    let options: FootprintShareOptions
    var terrain: TerrainGrid?
    let lines: [[GeoPoint]]

    init(scene: FootprintShareScene, options: FootprintShareOptions, terrain: TerrainGrid? = nil) {
        self.scene = scene
        self.options = options
        self.terrain = terrain
        lines = ShareTrack.lines(scene.points, hiding: options.hidePrivate ? scene.zones : [], trimming: options.trimEnds ? Self.trimMeters : 0)
            .map { $0.map(\.point) }
    }

    var canvas: CGSize { options.aspect.canvas }
    var story: Bool { options.aspect == .story }
    var cardRect: CGRect { CGRect(x: 12, y: canvas.height - 12 - 76, width: canvas.width - 24, height: 76) }
    var mapFrame: CGRect {
        let top: CGFloat = story ? 110 : 72
        return CGRect(x: 36, y: top, width: canvas.width - 72, height: cardRect.minY - 36 - top)
    }

    func render(scale: CGFloat = 3) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            let ink = RecapInk(context: context.cgContext)
            if options.base == .regions, let country = scene.regionCountry {
                drawRegionsCard(ink, country: country)
                return
            }
            let projection = mapProjection()
            switch options.base {
            case .coastline, .regions: drawCoastline(ink, projection: projection)
            case .dots: drawDots(ink, projection: projection)
            case .contours: drawContours(ink, projection: projection)
            }
            let zones = options.hidePrivate ? scene.zones : []
            if projection.needsLoupe {
                let focus = projection.rect(projection.focus)
                drawLoupe(ink, around: focus)
                drawStamps(ink, projection: projection, zones: zones, avoiding: focus.insetBy(dx: -40, dy: -40))
            } else {
                drawTrail(ink, projection: projection)
                drawStamps(ink, projection: projection, zones: zones, avoiding: .null)
            }
            drawMascot()
            drawCard(ink, title: scene.title, detail: scene.detail)
            drawFootnotes(ink, attribution: options.base == .contours && terrain != nil ? String(localized: "Terrain © Mapzen") : nil)
        }
    }

    func mapProjection() -> ShareProjection {
        let coordinates = lines.isEmpty ? scene.visited : lines.flatMap { $0 }
        let minimum: Double = scene.kind == .trip ? 2_000 : 60_000
        let bounds = CGRect(origin: .zero, size: canvas)
        let wide = ShareProjection(coordinates: coordinates, frame: mapFrame, canvas: bounds, zoomOut: options.zoomOut, minimumMeters: minimum)
        guard wide.needsLoupe else { return wide }
        return ShareProjection(coordinates: coordinates, frame: mapFrame, canvas: bounds, zoomOut: options.zoomOut, minimumMeters: minimum,
                               anchor: CGPoint(x: mapFrame.midX, y: mapFrame.maxY - 40))
    }

    func drawTrail(_ ink: RecapInk, projection: ShareProjection) {
        let accent = ink.color(.accent)
        let jumps = UIBezierPath()
        for (previous, next) in zip(lines, lines.dropFirst()) {
            guard let from = previous.last, let to = next.first, from.meters(to: to) >= Self.jumpMeters else { continue }
            jumps.move(to: projection.point(from))
            jumps.addLine(to: projection.point(to))
        }
        jumps.lineWidth = 1.2
        jumps.setLineDash([4, 5], count: 2, phase: 0)
        accent.withAlphaComponent(0.45).setStroke()
        jumps.stroke()
        let projected = lines.map { $0.map(projection.point) }
        let dots = UIBezierPath()
        for line in projected {
            guard let first = line.first else { continue }
            dots.move(to: first)
            line.dropFirst().forEach(dots.addLine)
        }
        dots.lineWidth = 2.4
        dots.lineCapStyle = .round
        dots.lineJoinStyle = .round
        dots.setLineDash([0, 6.5], count: 2, phase: 0)
        accent.withAlphaComponent(0.55).setStroke()
        dots.stroke()
        drawPaws(ink, along: projected, color: accent)
    }

    private func drawPaws(_ ink: RecapInk, along lines: [[CGPoint]], color: UIColor) {
        let length = lines.reduce(0) { total, line in total + zip(line, line.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }
        let spacing = max(24, length / 70)
        color.setFill()
        var step = 0
        for line in lines {
            var carried = spacing / 2
            for (from, to) in zip(line, line.dropFirst()) {
                let span = hypot(to.x - from.x, to.y - from.y)
                guard span > 0 else { continue }
                let angle = atan2(to.y - from.y, to.x - from.x)
                while carried <= span {
                    let t = carried / span, side: CGFloat = step.isMultiple(of: 2) ? 3.5 : -3.5
                    let center = CGPoint(x: from.x + (to.x - from.x) * t - sin(angle) * side, y: from.y + (to.y - from.y) * t + cos(angle) * side)
                    ink.transformed(around: center, scale: 1.25, rotation: angle + .pi / 2) { Self.paw(at: center).fill() }
                    carried += spacing
                    step += 1
                }
                carried -= span
            }
        }
    }

    private func drawStamps(_ ink: RecapInk, projection: ShareProjection, zones: [PrivacyZone], avoiding avoided: CGRect) {
        let candidates = scene.stamps.map { ShareStampCandidate(name: $0.name, at: $0.at, coordinate: $0.coordinate, point: projection.point($0.coordinate)) }
            .filter { !avoided.contains($0.point) }
        let bounds = CGRect(x: 28, y: 28, width: canvas.width - 56, height: cardRect.minY - 56)
        let style = Date.FormatStyle(timeZone: scene.timeZone).month(.twoDigits).day(.twoDigits)
        for (index, stamp) in ShareStamps.place(candidates, within: bounds, hiding: zones).enumerated() {
            let center = stamp.center
            ink.transformed(around: center, rotation: [-0.17, 0.12, -0.07, 0.1][index % 4]) {
                let ring = UIBezierPath(ovalIn: CGRect(x: center.x - 25, y: center.y - 25, width: 50, height: 50))
                ink.fill(ring, stamp.filled ? .accent : UIColor.pageBackground.withAlphaComponent(0.88))
                ink.color(.accent).setStroke()
                ring.lineWidth = 2
                ring.stroke()
                let text = stamp.filled ? UIColor.cardBackground : UIColor.accent
                let nameFont = RecapInk.font(stamp.name.count > 4 ? 9 : 12, .heavy)
                let name = ink.measure(stamp.name, nameFont, width: 44)
                ink.text(stamp.name, nameFont, text, at: CGPoint(x: center.x - name.width / 2, y: center.y - nameFont.lineHeight + 2), width: 44)
                let date = stamp.at.formatted(style), dateFont = RecapInk.font(7, .bold)
                let dateSize = ink.measure(date, dateFont, kern: 0.6)
                ink.text(date, dateFont, text, at: CGPoint(x: center.x - dateSize.width / 2, y: center.y + 3), kern: 0.6)
            }
        }
    }

    func drawMascot() {
        let side: CGFloat = story ? 96 : 64
        UIImage(named: "state-footprint")?.draw(in: CGRect(x: 8, y: 8, width: side, height: side))
    }

    func drawCard(_ ink: RecapInk, title: String, detail: String) {
        ink.card(cardRect, radius: 18, color: .cardBackground, shadow: 10)
        let wordmark = CGRect(x: cardRect.maxX - 16 - 53, y: cardRect.midY - 8, width: 53, height: 16)
        let textWidth = wordmark.minX - cardRect.minX - 28
        ink.text(title, RecapInk.font(20, .heavy), RecapInk.ink, at: CGPoint(x: cardRect.minX + 16, y: cardRect.minY + 14), width: textWidth)
        ink.text(detail, RecapInk.font(11, .medium), RecapInk.secondary, at: CGPoint(x: cardRect.minX + 16, y: cardRect.minY + 44), width: textWidth)
        UIImage(named: "Wordmark")?.withTintColor(ink.color(RecapInk.ink), renderingMode: .alwaysOriginal).draw(in: wordmark)
        UIImage(named: "WordmarkDot")?.withTintColor(ink.color(.accent), renderingMode: .alwaysOriginal).draw(in: wordmark)
    }

    func drawFootnotes(_ ink: RecapInk, attribution: String?) {
        let font = RecapInk.font(8, .semibold, rounded: false), y = cardRect.minY - 16
        if options.credit {
            let credit = "\(String(localized: "Made with \(Brand.name)")) · nyatabi.app"
            let width = ink.measure(credit, font).width
            ink.text(credit, font, RecapInk.secondary, at: CGPoint(x: cardRect.maxX - width - 4, y: y))
        }
        if let attribution { ink.text(attribution, font, RecapInk.secondary, at: CGPoint(x: cardRect.minX + 4, y: y)) }
    }

    static func paw(at center: CGPoint) -> UIBezierPath {
        let path = UIBezierPath(ovalIn: CGRect(x: center.x - 2.5, y: center.y + 0.9, width: 5, height: 4.2))
        for (x, y) in [(-2.75, -1.25), (-1, -2.75), (1, -2.75), (2.75, -1.25)] as [(CGFloat, CGFloat)] {
            path.append(UIBezierPath(ovalIn: CGRect(x: center.x + x - 1, y: center.y + y - 1, width: 2, height: 2)))
        }
        return path
    }
}

func shareColor(_ hex: Int) -> UIColor {
    UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}
