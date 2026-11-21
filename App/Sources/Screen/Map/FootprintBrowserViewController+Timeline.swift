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
        if dayAccessory.arrangedSubviews.isEmpty {
            dayAccessory.axis = .vertical
            dayAccessory.spacing = Spacing.s
            dayAccessory.addArrangedSubview(makeReplayRow())
            dayAccessory.addArrangedSubview(segmentCard)
        }
        segmentCard.isHidden = selectedSegment == nil
        if let selectedSegment { segmentCard.show(segmentContent(selectedSegment, in: timeline)) }
        panel.setAccessory(timeline.isEmpty ? nil : dayAccessory)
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

    private func segmentContent(_ index: Int, in timeline: [FootprintSegment]) -> FootprintSegmentCard.Content {
        let segment = timeline[index]
        let length = Duration.seconds(segment.range.duration).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        let neighbours = DayTimelineLayout.neighbours(of: index, in: timeline.map(\.kind))
        var content = FootprintSegmentCard.Content(title: "", detail: segmentSpan(segment, withLength: false))
        content.previous = neighbours.previous.map { previous in { [weak self] in self?.selectSegment(previous, toggles: false) } }
        content.next = neighbours.next.map { next in { [weak self] in self?.selectSegment(next, toggles: false) } }
        switch segment.kind {
        case .stay:
            content.title = String(localized: "Stay · \(length)")
            content.detail += "\n" + segment.evidence.title
            content.correction = segment.presetTitle
            content.menu = presetMenu(range: segment.range, center: segment.center, home: segment.center)
        case .move:
            let meters = TrackPoint.distance(dayPoints.filter { segment.range.contains($0.at) })
            let distance = Measurement(value: meters, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
            content.title = String(localized: "Moving · \(length)")
            content.detail += " · " + distance
            content.correction = segment.presetTitle
            content.menu = presetMenu(range: segment.range, center: nil, home: nil)
        case .gap:
            content.title = String(localized: "No record · \(length)")
        }
        return content
    }
}
