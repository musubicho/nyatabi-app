import LedgerDomain
import MapKit
import UIKit

final class FootprintCityAnnotation: NSObject, MKAnnotation {
    enum Kind { case visited, transit, unidentified }

    let id: String
    @objc dynamic var coordinate: CLLocationCoordinate2D
    @objc dynamic var title: String?
    @objc dynamic var subtitle: String?
    var kind: Kind
    var labelled = true
    var hasAppeared = false

    init(id: String, point: GeoPoint, title: String, kind: Kind = .visited) {
        self.id = id
        coordinate = CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
        self.title = title
        self.kind = kind
    }
}

extension FootprintBrowserViewController: MKMapViewDelegate {
    var mapPadding: UIEdgeInsets {
        UIEdgeInsets(top: view.safeAreaInsets.top + 74, left: 42, bottom: 24, right: 42)
    }

    func renderPlacesMap(_ cities: [LifetimeCity]) {
        let names = cities.map { city in
            FootprintCityAnnotation(id: FootprintBrowserData.id(city), point: city.center, title: displayName(city))
        }
        var annotations = names + data.transitCities(in: rangeInterval).map { city in
            FootprintCityAnnotation(id: FootprintBrowserData.id(city), point: city.center, title: displayName(city), kind: .transit)
        }
        if annotations.isEmpty {
            let locations = Dictionary(grouping: data.visits(in: rangeInterval).filter { $0.decision == .unresolved }, by: \.geocodeKey)
            annotations = locations.compactMap { key, visits in
                guard let visit = visits.first else { return nil }
                return FootprintCityAnnotation(id: key, point: visit.center, title: String(localized: "Place awaiting identification"), kind: .unidentified)
            }
        }
        updatePlaceAnnotations(annotations)
    }

    func renderCityMap(_ id: String) {
        let decision = data.decision(id)
        let visits = data.visits(in: rangeInterval).filter { $0.cityID == id && $0.decision == decision }
        let points = Dictionary(grouping: visits, by: \.geocodeKey).compactMap { _, visits -> FootprintCityAnnotation? in
            guard let visit = visits.first else { return nil }
            return FootprintCityAnnotation(id: visit.geocodeKey, point: visit.center, title: String(localized: "Recorded location"),
                                           kind: decision == .transit ? .transit : .visited)
        }
        updatePlaceAnnotations(points)
    }

    private func updatePlaceAnnotations(_ desired: [FootprintCityAnnotation]) {
        let existing = mapView.annotations.compactMap { $0 as? FootprintCityAnnotation }
        let byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = Set(desired.map(\.id))
        removePlaceAnnotations(existing.filter { !ids.contains($0.id) })
        var added: [FootprintCityAnnotation] = []
        for next in desired {
            guard let current = byID[next.id] else { added.append(next); continue }
            if current.title != next.title { current.title = next.title }
            if current.coordinate.latitude != next.coordinate.latitude || current.coordinate.longitude != next.coordinate.longitude {
                current.coordinate = next.coordinate
            }
            if current.kind != next.kind {
                current.kind = next.kind
                if let marker = mapView.view(for: current) as? MKMarkerAnnotationView { style(marker, next) }
            }
        }
        mapView.addAnnotations(added)
    }

    func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
        var delay: TimeInterval = 0
        for view in views {
            guard let place = view.annotation as? FootprintCityAnnotation, !place.hasAppeared else { continue }
            place.hasAppeared = true
            (view as? FootprintMarkerView)?.dropIn(delay: delay)
            delay = min(delay + 0.025, 0.15)
        }
    }

    func renderDayMap() {
        guard case .day(_, let date, _) = scope else { return }
        mapView.removeOverlays(mapView.overlays.filter { $0 is MKPolyline })
        let coloring = dayColoring
        var pieces: [[TrackSample]] = []
        for run in dayRuns where run.points.count > 1 {
            let samples = run.fine ? TrackSmoothing.smooth(run.samples) : run.samples
            let line = FootprintDayLine(samples: samples, coloring: coloring)
            line.fine = run.fine
            mapView.addOverlay(line, level: .aboveLabels)
            pieces.append(samples)
        }
        setTrackEnds(TrackEndpointAnnotation.pair(pieces, coloring: coloring))
        let points = dayTimeline.enumerated().filter { $0.element.kind == .stay }.map { index, stay in
            let annotation = FootprintCityAnnotation(id: "\(date)|stay-\(index)", point: stay.center, title: stay.presetTitle)
            annotation.subtitle = segmentSpan(stay)
            annotation.labelled = DayTimelineLayout.showsLabel(kind: .stay, duration: stay.range.duration)
            return annotation
        }
        updatePlaceAnnotations(points)
    }

    var dayColoring: TrackColoring {
        guard case .day(_, _, let zone) = scope else { return .clock(.current) }
        return .clock(TimeZone(identifier: zone) ?? .gmt)
    }

    func setTrackEnds(_ ends: [TrackEndpointAnnotation]) {
        mapView.removeAnnotations(mapView.annotations.filter { $0 is TrackEndpointAnnotation })
        mapView.addAnnotations(ends)
    }

    func fitMap(animated: Bool) {
        let places = mapView.annotations.compactMap { $0 as? FootprintCityAnnotation }
        var rect = mapView.overlays.filter { $0 is MKPolyline }.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
        for annotation in places {
            let point = MKMapPoint(annotation.coordinate)
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
        }
        guard !rect.isNull else { return }
        if rect.width < 1_000 && rect.height < 1_000, let center = places.first?.coordinate {
            rect = MKCircle(center: center, radius: 2_000).boundingMapRect
        }
        mapView.setVisibleMapRect(rect, edgePadding: mapPadding, animated: animated && !UIAccessibility.isReduceMotionEnabled)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        if let cluster = annotation as? MKClusterAnnotation {
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier, for: cluster)
            if let marker = view as? MKMarkerAnnotationView {
                marker.markerTintColor = .accent
                marker.glyphText = "\(cluster.memberAnnotations.count)"
                marker.glyphImage = nil
                marker.titleVisibility = .hidden
                marker.subtitleVisibility = .hidden
            }
            return view
        }
        if annotation is FootprintReplayHead { return replayHeadView(for: annotation) }
        if annotation is TrackEndpointAnnotation {
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: TrackEndpointView.reuseIdentifier)
                ?? TrackEndpointView(annotation: annotation, reuseIdentifier: TrackEndpointView.reuseIdentifier)
            view.annotation = annotation
            return view
        }
        guard let city = annotation as? FootprintCityAnnotation,
              let marker = mapView.dequeueReusableAnnotationView(withIdentifier: "footprint-city", for: city) as? MKMarkerAnnotationView else { return nil }
        style(marker, city)
        marker.glyphText = nil
        marker.titleVisibility = city.labelled ? .adaptive : .hidden
        if case .day = scope { marker.clusteringIdentifier = nil } else { marker.clusteringIdentifier = "footprint-cities" }
        marker.canShowCallout = scope != .overview
        return marker
    }

    private func style(_ marker: MKMarkerAnnotationView, _ city: FootprintCityAnnotation) {
        marker.markerTintColor = city.kind == .visited ? .accent : .secondaryLabel
        marker.glyphImage = MusubiIcon.glyph(for: city.kind == .transit ? "tram.fill" : "mappin", side: 15)
    }

    func mapView(_ mapView: MKMapView, didSelect annotation: any MKAnnotation) {
        if let cluster = annotation as? MKClusterAnnotation {
            var rect = MKMapRect.null
            for member in cluster.memberAnnotations {
                let point = MKMapPoint(member.coordinate)
                rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
            }
            mapView.setVisibleMapRect(rect, edgePadding: mapPadding, animated: true)
        } else if case .day = scope, let city = annotation as? FootprintCityAnnotation, let index = city.id.split(separator: "|stay-").last.flatMap({ Int($0) }) {
            if selectedSegment != index { selectSegment(index, toggles: false) }
        } else if scope == .overview, let city = annotation as? FootprintCityAnnotation, city.kind != .unidentified {
            mapView.deselectAnnotation(annotation, animated: false)
            select(.city(city.id))
        }
    }

    private func replayHeadView(for annotation: any MKAnnotation) -> MKAnnotationView {
        let view = mapView.dequeueReusableAnnotationView(withIdentifier: "footprint-replay-head") ?? MKAnnotationView(annotation: annotation, reuseIdentifier: "footprint-replay-head")
        view.annotation = annotation
        view.frame.size = CGSize(width: 18, height: 18)
        view.backgroundColor = .accent
        view.layer.cornerRadius = 9
        view.layer.borderWidth = 3
        view.layer.borderColor = UIColor.cardBackground.cgColor
        view.layer.shadowOpacity = 0.25
        view.layer.shadowRadius = 3
        view.layer.shadowOffset = CGSize(width: 0, height: 1)
        view.canShowCallout = false
        view.displayPriority = .required
        view.zPriority = .max
        view.accessibilityIdentifier = "footprint-replay-head"
        return view
    }

    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
        updateBaseFade()
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        if let renderer = baseRenderer(for: overlay) { return renderer }
        if let line = overlay as? FootprintReplayLine { return TrackGradient.renderer(for: line, width: 5) }
        if let line = overlay as? FootprintRangeLine { return TrackGradient.renderer(for: line, width: 3.5) }
        if let line = overlay as? FootprintDayLine, line.fine {
            let renderer = TrackGradient.renderer(for: line, width: 4)
            if replay != nil { renderer.alpha = 0.3 }
            return renderer
        }
        guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKPolylineRenderer(polyline: line)
        if line is FootprintDayLine, replay != nil { renderer.alpha = 0.3 }
        let coarse = (line as? FootprintDayLine)?.fine == false
        renderer.strokeColor = coarse ? .secondaryLabel : .accent
        renderer.lineDashPattern = coarse ? [2, 7] : nil
        renderer.lineWidth = coarse ? 3 : 3.5
        renderer.lineCap = .round
        renderer.lineJoin = .round
        return renderer
    }
}
