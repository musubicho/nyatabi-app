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

    private static func extent(_ points: [TrackPoint]) -> DateInterval? {
        guard points.count > 1, let first = points.first?.at, let last = points.last?.at, first < last else { return nil }
        return DateInterval(start: first, end: last)
    }
}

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
        mapView.setUserTrackingMode(.none, animated: false)
        replayHead.coordinate = trip.coordinate(0)
        mapView.addAnnotation(replayHead)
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
        dayTimelineView.playhead = playback.headTime
        dayTimelineView.reveal(playback.headTime)
        if Date() > replayRecenterAfter, !mapView.visibleMapRect.contains(MKMapPoint(coordinate)) {
            replayRecenterAfter = Date().addingTimeInterval(0.8)
            mapView.setCenter(coordinate, animated: true)
        }
        updateReplayControls()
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
