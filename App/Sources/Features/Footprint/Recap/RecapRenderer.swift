import LedgerDomain
import MapKit
import UIKit

struct RecapMaterials {
    var trip: TrailTrip
    var board: RecapStoryboard
    var summary: RecapSummary
    var options: RecapOptions
    var names: [[String]]
    var photos: [String: UIImage]
}

final class RecapRenderer {
    struct Span {
        var start: TimeInterval
        var drawStart: TimeInterval
        var settleStart: TimeInterval
        var end: TimeInterval
    }

    let materials: RecapMaterials
    let canvas: CGSize
    let area: CGRect
    let insets: UIEdgeInsets
    let spans: [Span]
    private(set) var maps: [Int: RecapChapterMap] = [:]
    private var unitCache: [Int: [CGPoint]] = [:]

    var trip: TrailTrip { materials.trip }
    var board: RecapStoryboard { materials.board }
    var options: RecapOptions { materials.options }
    var portrait: Bool { options.aspect == .portrait }

    init(_ materials: RecapMaterials) {
        self.materials = materials
        canvas = materials.options.aspect.canvas
        let portrait = materials.options.aspect == .portrait
        area = portrait ? CGRect(origin: .zero, size: canvas) : CGRect(x: 0, y: 0, width: 430, height: 360)
        insets = portrait ? UIEdgeInsets(top: 190, left: 44, bottom: 110, right: 44) : UIEdgeInsets(top: 48, left: 48, bottom: 64, right: 48)
        spans = materials.board.chapters.indices.map { chapter in
            let cues = materials.board.cues.filter { $0.beat.chapter == chapter }
            let draw = cues.first { if case .draw = $0.beat { true } else { false } }
            guard let first = cues.first, let settle = cues.last else { return Span(start: 0, drawStart: 0, settleStart: 0, end: 0) }
            return Span(start: first.start, drawStart: draw?.start ?? settle.start, settleStart: settle.start, end: settle.end)
        }
    }

    func chapter(at time: TimeInterval) -> Int? {
        spans.firstIndex { time >= $0.start && time < $0.end }
    }

    func prepare(at time: TimeInterval) async {
        let upcoming = spans.firstIndex { time < $0.end } ?? spans.count
        for chapter in maps.keys where chapter < upcoming - 1 {
            maps[chapter] = nil
            unitCache[chapter] = nil
        }
        guard upcoming < spans.count, maps[upcoming] == nil else { return }
        let rect = RecapMaps.rect(trip, points: board.chapters[upcoming].points, area: area.size, insets: insets)
        let map = await RecapMaps.chapter(rect, area: area.size)
        maps[upcoming] = map
        unitCache[upcoming] = trip.points.indices.map { map.unit(trip.coordinate($0)) }
    }

    func draw(at time: TimeInterval, in context: CGContext) {
        let ink = RecapInk(context: context)
        ink.card(CGRect(origin: .zero, size: canvas), radius: 0, color: .pageBackground)
        guard let (cue, progress) = board.cue(at: time) else { return }
        switch cue.beat {
        case .opening:
            drawOpening(ink, time: time)
        case .ending:
            drawEnding(ink, time: time - cue.start)
        default:
            if let chapter = cue.beat.chapter { drawChapter(chapter, cue: cue, progress: progress, time: time, ink: ink) }
        }
        ink.faded(veil(at: time)) { ink.card(CGRect(origin: .zero, size: canvas), radius: 0, color: .pageBackground) }
        drawChrome(ink, cue: cue, time: time)
    }

    private func veil(at time: TimeInterval) -> CGFloat {
        let edges = spans.flatMap { [$0.start, $0.end] }
        let distance = edges.map { abs(time - $0) }.min() ?? .infinity
        return CGFloat.ease(1 - CGFloat(distance / 0.22))
    }

    private func drawChrome(_ ink: RecapInk, cue: RecapCue, time: TimeInterval) {
        let segments = board.chapters.count + 2
        let current: Int, fraction: CGFloat
        switch cue.beat {
        case .opening: (current, fraction) = (0, CGFloat(time / cue.duration))
        case .ending: (current, fraction) = (segments - 1, CGFloat((time - cue.start) / cue.duration))
        default:
            let chapter = cue.beat.chapter ?? 0, span = spans[chapter]
            (current, fraction) = (chapter + 1, CGFloat((time - span.start) / (span.end - span.start)))
        }
        let light: Bool = if case .photo = cue.beat { true } else { false }
        if portrait {
            ink.progress(CGRect(x: 24, y: canvas.height - 31, width: canvas.width - 48, height: 3), segments: segments, current: current, fraction: fraction, light: light)
        } else {
            ink.progress(CGRect(x: area.maxX + 18, y: canvas.height - 22, width: canvas.width - area.maxX - 36, height: 3), segments: segments, current: current, fraction: fraction, light: false)
        }
        guard options.watermark else { return }
        if case .ending = cue.beat {
            ink.watermark(CGPoint(x: canvas.width - 16, y: canvas.height - (portrait ? 70 : 52)), alignRight: true)
        } else if portrait {
            ink.watermark(CGPoint(x: canvas.width - 16, y: 40), alignRight: true)
        } else {
            ink.watermark(CGPoint(x: 14, y: canvas.height - 44), alignRight: false)
        }
    }

    func head(_ chapter: Int, cue: RecapCue, progress: Double) -> Double {
        let points = board.chapters[chapter].points
        switch cue.beat {
        case .overview: return Double(points.lowerBound)
        case .draw(_, let from, let to): return from + (to - from) * Double(CGFloat.ease(CGFloat(progress)))
        case .stop(_, let stop), .photo(_, let stop): return Double(board.chapters[chapter].stops[stop].stay.points.lowerBound)
        default: return Double(points.upperBound - 1)
        }
    }

    func reached(_ chapter: Int, cue: RecapCue) -> Int {
        if case .settle = cue.beat { return board.chapters[chapter].stops.count }
        return board.cues.filter { $0.start <= cue.start && $0.beat.chapter == chapter && $0.beat.isStop }.count
    }

    func camera(_ chapter: Int, head: Double, time: TimeInterval) -> (center: CGPoint, zoom: CGFloat) {
        let span = spans[chapter]
        let inward = CGFloat.ease(CGFloat((time - span.drawStart) / 0.8))
        let outward = CGFloat.ease(CGFloat((time - span.settleStart) / RecapStoryboard.settleLength))
        let follow = inward * (1 - outward)
        let zoom = 1 + (RecapMaps.followZoom - 1) * follow
        guard let units = unitCache[chapter] else { return (CGPoint(x: 0.5, y: 0.5), 1) }
        let target = unit(head, units)
        let center = CGPoint(x: 0.5 + (target.x - 0.5) * follow, y: 0.5 + (target.y - 0.5) * follow)
        let margin = 0.5 / zoom
        return (CGPoint(x: min(max(center.x, margin), 1 - margin), y: min(max(center.y, margin), 1 - margin)), zoom)
    }

    func units(_ chapter: Int) -> [CGPoint]? { unitCache[chapter] }

    func unit(_ position: Double, _ units: [CGPoint]) -> CGPoint {
        let lower = Int(position.rounded(.down)), upper = min(lower + 1, units.count - 1)
        let t = CGFloat(position - Double(lower))
        return CGPoint(x: units[lower].x + (units[upper].x - units[lower].x) * t, y: units[lower].y + (units[upper].y - units[lower].y) * t)
    }

    func screen(_ unit: CGPoint, camera: (center: CGPoint, zoom: CGFloat)) -> CGPoint {
        CGPoint(x: area.midX + (unit.x - camera.center.x) * area.width * camera.zoom,
                y: area.midY + (unit.y - camera.center.y) * area.height * camera.zoom)
    }

    private func drawChapter(_ chapter: Int, cue: RecapCue, progress: Double, time: TimeInterval, ink: RecapInk) {
        let head = head(chapter, cue: cue, progress: progress)
        let camera = camera(chapter, head: head, time: time)
        let context = ink.context
        context.saveGState()
        context.clip(to: area)
        if let map = maps[chapter] {
            func place(_ snapshot: RecapSnapshot) -> CGRect {
                let a = screen(snapshot.frame.origin, camera: camera), b = screen(CGPoint(x: snapshot.frame.maxX, y: snapshot.frame.maxY), camera: camera)
                return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
            }
            if let overview = map.overview { overview.image.draw(in: place(overview)) }
            if let detail = map.detail {
                detail.image.draw(in: place(detail), blendMode: .normal, alpha: (camera.zoom - 1) / (RecapMaps.followZoom - 1))
            }
        }
        if let units = unitCache[chapter] {
            drawTrail(chapter, head: head, cue: cue, units: units, camera: camera, ink: ink)
        }
        drawStopCallouts(chapter, cue: cue, time: time, camera: camera, ink: ink)
        context.restoreGState()
        drawChapterTitle(chapter, cue: cue, time: time, ink: ink)
        if case .photo(_, let stop) = cue.beat { drawPhoto(chapter, stop: stop, cue: cue, time: time, ink: ink) }
    }

    private func drawTrail(_ chapter: Int, head: Double, cue: RecapCue, units: [CGPoint], camera: (center: CGPoint, zoom: CGFloat), ink: RecapInk) {
        let screen = units.map { self.screen($0, camera: camera) }
        let markers = board.chapters[chapter].stops.prefix(reached(chapter, cue: cue)).map(\.stay.points.lowerBound)
        let frame = TrailFrame(style: options.style, head: head, showsRemaining: true, remaining: 0.34, end: Double(board.chapters[chapter].points.upperBound - 1),
                               markers: Array(markers))
        for stroke in TrailPainter(trip: trip, screen: screen, frame: frame).paint() {
            let color = ink.color(stroke.color).cgColor
            ink.context.saveGState()
            ink.context.addPath(stroke.path)
            if stroke.filled {
                ink.context.setFillColor(color)
                ink.context.fillPath()
            } else {
                ink.context.setStrokeColor(color)
                ink.context.setLineWidth(stroke.width)
                ink.context.setLineCap(.round)
                ink.context.setLineJoin(.round)
                if let dash = stroke.dash { ink.context.setLineDash(phase: 0, lengths: dash.map { CGFloat($0.doubleValue) }) }
                ink.context.strokePath()
            }
            ink.context.restoreGState()
        }
    }
}

extension RecapBeat {
    var chapter: Int? {
        switch self {
        case .overview(let chapter), .draw(let chapter, _, _), .stop(let chapter, _), .photo(let chapter, _), .settle(let chapter): chapter
        case .opening, .ending: nil
        }
    }

    var isStop: Bool {
        if case .stop = self { true } else { false }
    }

    var stop: Int? {
        switch self {
        case .stop(_, let stop), .photo(_, let stop): stop
        default: nil
        }
    }
}
