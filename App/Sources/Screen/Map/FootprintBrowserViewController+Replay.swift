import LedgerDomain
import MapKit
import UIKit

enum DayReplay {
    static func range(selected: DateInterval?, points: [TrackPoint]) -> DateInterval? {
        if let selected, let span = extent(points.filter { selected.contains($0.at) }) { return span }
        var stretch: [TrackPoint] = []
        for point in points.reversed() {
            if DayTrackStyle.isFine(point.source) {
                if let first = stretch.first, first.at.timeIntervalSince(point.at) > FootprintTimeline.gap { break }
                stretch.insert(point, at: 0)
            } else if !stretch.isEmpty {
                break
            }
        }
        return extent(stretch) ?? extent(points)
    }

    static func distance(_ points: [TrackPoint], upTo head: Double) -> Double {
        guard points.count > 1, head > 0 else { return 0 }
        let whole = min(Int(head.rounded(.down)), points.count - 1)
        var meters = TrackPoint.distance(Array(points[0...whole]))
        if whole + 1 < points.count {
            meters += points[whole].point.meters(to: points[whole + 1].point) * (head - Double(whole))
        }
        return meters
    }

    private static func extent(_ points: [TrackPoint]) -> DateInterval? {
        guard points.count > 1, let first = points.first?.at, let last = points.last?.at, first < last else { return nil }
        return DateInterval(start: first, end: last)
    }
}

enum DayCamera {
    static let recentWindow: TimeInterval = 2 * 3_600

    static func recent(_ points: [TrackPoint], now: Date) -> [TrackPoint] {
        let recent = points.filter { now.timeIntervalSince($0.at) <= recentWindow && $0.at <= now }
        return recent.isEmpty ? points.last.map { [$0] } ?? [] : recent
    }
}

final class FootprintReplayLine: TimedTrackLine {}

final class FootprintReplayHead: NSObject, MKAnnotation {
    @objc dynamic var coordinate = CLLocationCoordinate2D()
}

extension FootprintBrowserViewController {
    func toggleReplay() {
        guard let replay else { return startReplay() }
        replay.toggle()
        updateReplayControls()
    }

    func stopReplay() {
        guard replay != nil else { return }
        replay?.pause()
        replay = nil
        replayTask?.cancel()
        mapView.removeAnnotation(replayHead)
        if let replayLine { mapView.removeOverlay(replayLine) }
        replayLine = nil
        replaySamples = []
        dimDayLines(false)
        dayTimelineView.playhead = nil
        updateReplayControls()
    }

    private func startReplay() {
        let timeline = dayTimeline
        let selected = selectedSegment.flatMap { timeline.indices.contains($0) ? timeline[$0].range : nil }
        guard let range = DayReplay.range(selected: selected, points: dayPoints) else { return }
        let trip = TrailTrip(title: "", timeZone: .current, points: dayPoints.filter { range.contains($0.at) }, expenses: [], places: [], checkIns: [], countries: 0)
        let playback = TrailPlayback(trip: trip, motion: .realTime)
        replay = playback
        replaySamples = TrackSmoothing.smooth(trip.points.map(TrackSample.init))
        mapView.setUserTrackingMode(.none, animated: false)
        replayHead.coordinate = trip.coordinate(0)
        mapView.addAnnotation(replayHead)
        replayDrawnAt = .distantPast
        dimDayLines(true)
        let rect = trip.points.reduce(MKMapRect.null) { rect, point in
            let mapPoint = MKMapPoint(CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude))
            return rect.union(MKMapRect(x: mapPoint.x, y: mapPoint.y, width: 1, height: 1))
        }
        let shown = rect.width < 1_500 && rect.height < 1_500 ? MKCircle(center: MKMapPoint(x: rect.midX, y: rect.midY).coordinate, radius: 400).boundingMapRect : rect
        mapView.setVisibleMapRect(shown, edgePadding: mapPadding, animated: !UIAccessibility.isReduceMotionEnabled)
        replayRecenterAfter = Date().addingTimeInterval(1.2)
        playback.play()
        replayTask = Task { [weak self] in
            for await _ in Observations({ (playback.progress, playback.isPlaying, playback.speed) }) {
                guard let self, replay === playback else { return }
                renderReplayFrame(playback)
            }
        }
        updateReplayControls()
    }

    private func renderReplayFrame(_ playback: TrailPlayback) {
        let points = playback.trip.points, head = playback.head
        let lower = min(Int(head.rounded(.down)), points.count - 1), upper = min(lower + 1, points.count - 1), fraction = head - Double(lower)
        let from = playback.trip.coordinate(lower), to = playback.trip.coordinate(upper)
        let coordinate = CLLocationCoordinate2D(latitude: from.latitude + (to.latitude - from.latitude) * fraction,
                                                longitude: from.longitude + (to.longitude - from.longitude) * fraction)
        replayHead.coordinate = coordinate
        drawReplayLine(playback, head: coordinate)
        dayTimelineView.playhead = playback.headTime
        dayTimelineView.reveal(playback.headTime)
        if Date() > replayRecenterAfter, !mapView.visibleMapRect.contains(MKMapPoint(coordinate)) {
            replayRecenterAfter = Date().addingTimeInterval(0.8)
            mapView.setCenter(coordinate, animated: true)
        }
        updateReplayControls()
    }

    private func drawReplayLine(_ playback: TrailPlayback, head: CLLocationCoordinate2D) {
        let now = Date()
        guard now.timeIntervalSince(replayDrawnAt) >= 0.1 || !playback.isPlaying else { return }
        replayDrawnAt = now
        let time = playback.headTime
        let samples = replaySamples.prefix { $0.at < time } + [TrackSample(latitude: head.latitude, longitude: head.longitude, at: time)]
        let line = FootprintReplayLine(samples: Array(samples), coloring: dayColoring)
        mapView.addOverlay(line, level: .aboveLabels)
        if let replayLine { mapView.removeOverlay(replayLine) }
        replayLine = line
    }

    private func dimDayLines(_ dim: Bool) {
        for overlay in mapView.overlays where overlay is FootprintDayLine { mapView.renderer(for: overlay)?.alpha = dim ? 0.3 : 1 }
    }

    private func updateReplayControls() {
        renderCard()
    }
}
