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

final class FootprintReplayLine: MKPolyline {}

final class FootprintReplayHead: NSObject, MKAnnotation {
    @objc dynamic var coordinate = CLLocationCoordinate2D()
}

extension FootprintBrowserViewController {
    func makeReplayRow() -> UIView {
        playButton.accessibilityIdentifier = "footprint-replay-play"
        playButton.addAction(UIAction { [weak self] _ in self?.toggleReplay() }, for: .primaryActionTriggered)
        speedButton.showsMenuAsPrimaryAction = true
        speedButton.accessibilityIdentifier = "footprint-replay-speed"
        for button in [playButton, speedButton] { button.setContentHuggingPriority(.required, for: .horizontal) }
        updateReplayControls()
        let row = UIStackView(arrangedSubviews: [playButton, speedButton, dayTimelineView])
        row.alignment = .top
        row.spacing = Spacing.s
        return row
    }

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
        dimDayLines(false)
        dayTimelineView.playhead = nil
        updateReplayControls()
        if case .day = scope { renderDay() }
    }

    private func startReplay() {
        let timeline = dayTimeline
        let selected = selectedSegment.flatMap { timeline.indices.contains($0) ? timeline[$0].range : nil }
        guard let range = DayReplay.range(selected: selected, points: dayPoints) else { return }
        let trip = TrailTrip(title: "", timeZone: .current, points: dayPoints.filter { range.contains($0.at) }, expenses: [], places: [], checkIns: [], countries: 0)
        let playback = TrailPlayback(trip: trip, motion: .realTime)
        replay = playback
        mapView.setUserTrackingMode(.none, animated: false)
        replayHead.coordinate = trip.coordinate(0)
        mapView.addAnnotation(replayHead)
        replayDrawnAt = .distantPast
        dimDayLines(true)
        let rect = trip.points.reduce(MKMapRect.null) { rect, point in
            let mapPoint = MKMapPoint(CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude))
            return rect.union(MKMapRect(x: mapPoint.x, y: mapPoint.y, width: 1, height: 1))
        }
        mapView.setVisibleMapRect(rect, edgePadding: mapPadding, animated: !UIAccessibility.isReduceMotionEnabled)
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
        drawReplayLine(playback, upTo: lower, head: coordinate)
        let distance = Measurement(value: DayReplay.distance(points, upTo: head), unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
        panel.setSubtitle(playback.headTime.formatted(date: .omitted, time: .shortened) + " · " + distance)
        dayTimelineView.playhead = playback.headTime
        dayTimelineView.reveal(playback.headTime)
        if Date() > replayRecenterAfter, !mapView.visibleMapRect.contains(MKMapPoint(coordinate)) {
            replayRecenterAfter = Date().addingTimeInterval(0.8)
            mapView.setCenter(coordinate, animated: true)
        }
        updateReplayControls()
    }

    private func drawReplayLine(_ playback: TrailPlayback, upTo lower: Int, head: CLLocationCoordinate2D) {
        let now = Date()
        guard now.timeIntervalSince(replayDrawnAt) >= 0.1 || !playback.isPlaying else { return }
        replayDrawnAt = now
        let coordinates = (0...lower).map { playback.trip.coordinate($0) } + [head]
        let line = FootprintReplayLine(coordinates: coordinates, count: coordinates.count)
        mapView.addOverlay(line, level: .aboveLabels)
        if let replayLine { mapView.removeOverlay(replayLine) }
        replayLine = line
    }

    private func dimDayLines(_ dim: Bool) {
        for overlay in mapView.overlays where overlay is FootprintDayLine { mapView.renderer(for: overlay)?.alpha = dim ? 0.3 : 1 }
    }

    private func updateReplayControls() {
        let playing = replay?.isPlaying == true
        playButton.configuration?.image = UIImage(systemName: playing ? "pause.fill" : "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        playButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: Spacing.xs, leading: Spacing.s, bottom: Spacing.xs, trailing: Spacing.s)
        playButton.accessibilityLabel = playing ? String(localized: "Pause") : String(localized: "Replay")
        speedButton.isHidden = replay == nil
        let speed = replay?.speed ?? 1
        speedButton.configuration?.title = Self.speedLabel(speed)
        speedButton.menu = UIMenu(children: TrailPlayback.speeds.map { value in
            UIAction(title: Self.speedLabel(value), state: value == speed ? .on : .off) { [weak self] _ in self?.replay?.speed = value }
        })
    }

    private static func speedLabel(_ speed: Double) -> String {
        "\(speed.formatted(.number.precision(.fractionLength(0...1))))×"
    }
}
