import LedgerDomain
import MapKit
import UIKit

final class FootprintRangeLine: TimedTrackLine {}

enum RangeTrackPieces {
    static func make(_ points: [TrackPoint], budget: Int) -> [[TrackSample]] {
        var runs: [[TrackPoint]] = []
        for point in points {
            if let last = runs.last?.last, point.at.timeIntervalSince(last.at) <= LifetimeTrack.gap, point.segmentID == last.segmentID {
                runs[runs.count - 1].append(point)
            } else {
                runs.append([point])
            }
        }
        var tolerance = 1.0
        var result = runs
        while result.map(\.count).reduce(0, +) > budget, tolerance < 1_000_000 {
            result = runs.map { run in LifetimeTrack.kept(run.map(\.point), tolerance: tolerance).map { run[$0] } }
            tolerance *= 2
        }
        return result.map { TrackSmoothing.smooth($0.map(TrackSample.init)) }
    }
}

extension FootprintBrowserViewController {
    var showsRangeTrack: Bool {
        scope == .overview && range.showsTrack(now: .now, calendar: .current)
    }

    var rangeIsOneDay: Bool { (rangeInterval?.duration ?? .infinity) <= 86_400 + 3_600 }

    func renderRangeTrack() {
        guard showsRangeTrack, let interval = rangeInterval else {
            rangeTask?.cancel()
            rangeTrackKey = nil
            rangeTrack = []
            rangeMeters = nil
            drawRangeTrack()
            return
        }
        let minute = { (date: Date) in Int(date.timeIntervalSince1970 / 60) }
        let key = "\(range.key)|\(minute(interval.start))|\(minute(interval.end))|\(recorder.revision)"
        guard key != rangeTrackKey else { drawRangeTrack(); return }
        rangeTrackKey = key
        rangeTask?.cancel()
        let store = recorder.store
        rangeTask = Task { [weak self] in
            let (segments, meters) = await Task.detached(priority: .userInitiated) { () -> ([[TrackSample]], Double) in
                let points = (try? store.points(in: [interval])) ?? []
                let full = LifetimeTrack.segments(points, trips: [])
                let meters = full.reduce(0) { total, segment in total + zip(segment.points, segment.points.dropFirst()).reduce(0) { $0 + $1.0.meters(to: $1.1) } }
                return (RangeTrackPieces.make(points, budget: 3_000), meters)
            }.value
            guard let self, !Task.isCancelled, rangeTrackKey == key else { return }
            rangeTrack = segments
            rangeMeters = meters
            drawRangeTrack()
            updateStatus()
            if fitsRangeOnLoad, !segments.isEmpty {
                fitsRangeOnLoad = false
                fitMap(animated: true)
            }
        }
    }

    func drawRangeTrack() {
        mapView.removeOverlays(mapView.overlays.filter { $0 is FootprintRangeLine })
        guard showsRangeTrack else {
            if scope == .overview { setTrackEnds([]) }
            return
        }
        let coloring = rangeColoring
        for piece in rangeTrack where piece.count > 1 {
            mapView.addOverlay(FootprintRangeLine(samples: piece, coloring: coloring), level: .aboveLabels)
        }
        setTrackEnds(TrackEndpointAnnotation.pair(rangeTrack, coloring: coloring))
    }

    // Clock colours would repeat every day, so a longer range colours by progress.
    private var rangeColoring: TrackColoring {
        guard !rangeIsOneDay, let first = rangeTrack.first?.first?.at, let last = rangeTrack.last?.last?.at, first < last else { return .clock(.current) }
        return .span(DateInterval(start: first, end: last))
    }

    func rangeSummary(cities: Int, countries: Int, stays: Int) -> String {
        var parts: [String] = []
        if showsRangeTrack, let rangeMeters {
            parts.append((rangeMeters / 1_000).formatted(.number.precision(.fractionLength(rangeMeters < 10_000 ? 1 : 0))) + " " + String(localized: "km"))
        }
        parts.append(String(AttributedString(localized: "^[\(stays) stay](inflect: true)").characters))
        parts.append(String(AttributedString(localized: "^[\(cities) city](inflect: true)").characters))
        if countries > 1 { parts.append(String(AttributedString(localized: "^[\(countries) country or region](inflect: true)").characters)) }
        return parts.joined(separator: " · ")
    }

    func timelineRows(_ visits: [FootprintVisit]) -> [Row] {
        guard rangeIsOneDay else { return [] }
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return visits.filter(\.hasStay).sorted { $0.startedAt < $1.startedAt }.map { visit in
            formatter.timeZone = visit.timeZone
            let city = visit.cityID.flatMap(data.place).map(displayName) ?? String(localized: "Place awaiting identification")
            return Row(id: .visit(visit.id), section: String(localized: "Timeline"), title: city,
                       subtitle: formatter.string(from: visit.startedAt, to: visit.endedAt), selectable: visit.cityID != nil, symbol: "clock")
        }
    }
}
