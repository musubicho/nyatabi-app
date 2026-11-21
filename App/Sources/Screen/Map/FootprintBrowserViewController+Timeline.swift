import LedgerDomain
import MapKit
import UIKit

extension FootprintBrowserViewController {
    var isToday: Bool { dayInterval?.contains(Date()) ?? false }

    func renderTimeline() {
        guard case .day = scope, let day = dayInterval else {
            panel.setAccessory(nil)
            mapView.showsUserLocation = false
            return
        }
        let now = Date(), timeline = dayTimeline, today = day.contains(now)
        if let selected = selectedSegment, !timeline.indices.contains(selected) { selectedSegment = nil }
        let span = DayTimelineLayout.span(segments: timeline.map(\.range), day: day, now: now)
        dayTimelineView.onSelect = { [weak self] in self?.selectSegment($0) }
        dayTimelineView.update(timeline, span: span, visibleFraction: DayTimelineLayout.visibleFraction(span: span, today: today),
                               now: today ? now : nil, selected: selectedSegment)
        dayCard.onPlay = { [weak self] in self?.toggleReplay() }
        renderCard(timeline)
        panel.setAccessory(timeline.isEmpty ? nil : dayCard)
        mapView.showsUserLocation = today && recorder.authorization != .notDetermined && recorder.authorization != .denied
    }

    func fitDay(animated: Bool) {
        guard isToday, selectedSegment == nil else { return fitMap(animated: animated) }
        let animated = animated && !UIAccessibility.isReduceMotionEnabled
        var rect = DayCamera.recent(dayPoints, now: Date()).reduce(MKMapRect.null) { rect, point in
            let mapPoint = MKMapPoint(CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude))
            return rect.union(MKMapRect(x: mapPoint.x, y: mapPoint.y, width: 1, height: 1))
        }
        if mapView.showsUserLocation, let location = mapView.userLocation.location {
            let mapPoint = MKMapPoint(location.coordinate)
            rect = rect.union(MKMapRect(x: mapPoint.x, y: mapPoint.y, width: 1, height: 1))
        }
        guard !rect.isNull else { return fitMap(animated: animated) }
        if rect.width < 1_500 && rect.height < 1_500 {
            rect = MKCircle(center: MKMapPoint(x: rect.midX, y: rect.midY).coordinate, radius: 400).boundingMapRect
        }
        mapView.setVisibleMapRect(rect, edgePadding: mapPadding, animated: animated)
    }

    func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
        guard isToday, recorder.outing != nil, selectedSegment == nil, replay == nil, let coordinate = userLocation.location?.coordinate else { return }
        guard !mapView.visibleMapRect.contains(MKMapPoint(coordinate)) else { return }
        mapView.setCenter(coordinate, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func selectSegment(_ index: Int, toggles: Bool = true) {
        let timeline = dayTimeline
        guard timeline.indices.contains(index) else { return }
        stopReplay()
        selectedSegment = toggles && selectedSegment == index ? nil : index
        renderTimeline()
        refreshCompactDetent()
        guard let selectedSegment else {
            for annotation in mapView.selectedAnnotations { mapView.deselectAnnotation(annotation, animated: true) }
            return fitDay(animated: true)
        }
        focusSegment(selectedSegment)
        dayTimelineView.reveal(timeline[selectedSegment].range.start)
        if let pin = mapView.annotations.compactMap({ $0 as? FootprintCityAnnotation }).first(where: { $0.id.hasSuffix("|stay-\(selectedSegment)") }) {
            mapView.selectAnnotation(pin, animated: true)
        } else {
            for annotation in mapView.selectedAnnotations { mapView.deselectAnnotation(annotation, animated: true) }
        }
    }

    func segmentSpan(_ segment: FootprintSegment, withLength: Bool = true) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = dayZone
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        let length = Duration.seconds(segment.range.duration).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        let span = formatter.string(from: segment.range.start) + "–" + formatter.string(from: segment.range.end)
        return withLength ? span + " · " + length : span
    }

    private var dayZone: TimeZone {
        guard case .day(_, _, let zone) = scope else { return .current }
        return TimeZone(identifier: zone) ?? .current
    }

    func renderCard(_ timeline: [FootprintSegment]? = nil) {
        let timeline = timeline ?? dayTimeline
        if let replay {
            let distance = Self.distanceText(DayReplay.distance(replay.trip.points, upTo: replay.head))
            let speed = replay.speed
            let menu = UIMenu(children: TrailPlayback.speeds.map { value in
                UIAction(title: Self.speedLabel(value), state: value == speed ? .on : .off) { [weak self] _ in self?.replay?.speed = value }
            })
            return dayCard.show(.init(title: replay.headTime.formatted(date: .omitted, time: .shortened) + " · " + distance, detail: nil,
                                      trailing: .menu(Self.speedLabel(speed), menu), playing: replay.isPlaying))
        }
        if let selectedSegment, timeline.indices.contains(selectedSegment) {
            return dayCard.show(selectedContent(selectedSegment, in: timeline))
        }
        guard let latest = timeline.last(where: { $0.kind != .gap }) else { return dayCard.show(.init(title: "", detail: nil)) }
        dayCard.show(.init(title: summary(latest), detail: segmentSpan(latest, withLength: false),
                           trailing: .text(Self.distanceText(LifetimeTrack.distance(daySegments)))))
    }

    static func distanceText(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
    }

    static func speedLabel(_ speed: Double) -> String {
        "\(speed.formatted(.number.precision(.fractionLength(0...1))))×"
    }

    private func summary(_ segment: FootprintSegment, short: Bool = false) -> String {
        let length = Duration.seconds(segment.range.duration).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        switch segment.kind {
        case .stay: return String(localized: "Stay · \(length)")
        case .move:
            let distance = Self.distanceText(TrackPoint.distance(dayPoints.filter { segment.range.contains($0.at) }))
            return short ? String(localized: "Moving \(distance)") : String(localized: "Moving \(distance) · \(length)")
        case .gap: return String(localized: "No record · \(length)")
        }
    }

    private func selectedContent(_ index: Int, in timeline: [FootprintSegment]) -> FootprintDayCard.Content {
        let segment = timeline[index]
        let neighbours = DayTimelineLayout.neighbours(of: index, in: timeline.map(\.kind))
        var content = FootprintDayCard.Content(title: summary(segment), detail: segmentSpan(segment, withLength: false))
        content.previous = neighbours.previous.map { previous in .init(label: summary(timeline[previous], short: true)) { [weak self] in self?.selectSegment(previous, toggles: false) } }
        content.next = neighbours.next.map { next in .init(label: summary(timeline[next], short: true)) { [weak self] in self?.selectSegment(next, toggles: false) } }
        switch segment.kind {
        case .stay: content.trailing = .menu(segment.presetTitle, presetMenu(range: segment.range, center: segment.center, home: segment.center))
        case .move: content.trailing = .menu(segment.presetTitle, presetMenu(range: segment.range, center: nil, home: nil))
        case .gap: break
        }
        return content
    }
}
