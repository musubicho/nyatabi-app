import LedgerDomain
import MapKit
import UIKit

final class JourneyMapView: UIView {
    let mapView = MKMapView()
    let model: JourneyMapModel
    let interactive: Bool
    var date: String? { didSet { if date != oldValue { needsFit = autoFits; setNeedsUpdateProperties() } } }
    var showsIdeas = false { didSet { if showsIdeas != oldValue { setNeedsUpdateProperties() } } }
    var showsExpenses = false { didSet { if showsExpenses != oldValue { setNeedsUpdateProperties() } } }
    var showsTrack = false { didSet { if showsTrack != oldValue { setNeedsUpdateProperties() } } }
    var showsCompanions = false { didSet { if showsCompanions != oldValue { setNeedsUpdateProperties() } } }
    var onCompanionAction: (EntityID, CompanionAction) -> Void = { _, _ in }
    var selection: JourneyMapSelection? { didSet { if selection != oldValue { refreshViews() } } }
    var chromeInsets = UIEdgeInsets(top: Spacing.xl, left: Spacing.xl, bottom: Spacing.xl, right: Spacing.xl)
    var onPick: ([JourneyMapSelection]) -> Void = { _ in }
    private(set) var markers: [JourneyMapMarker] = []
    private let autoFits: Bool
    private var needsFit = true
    private var fittedSize = CGSize.zero
    private var markerAnnotations: [String: JourneyMarkerAnnotation] = [:]
    private var legAnnotations: [String: JourneyLegAnnotation] = [:]
    private var lines: [String: JourneyLegLine] = [:]
    private var trackLine: FootprintTrackLine?
    private var trackEnds: [TrackEndpointAnnotation] = []
    private var companionAnnotations: [EntityID: CompanionAnnotation] = [:]

    init(model: JourneyMapModel, interactive: Bool) {
        self.model = model
        self.interactive = interactive
        autoFits = !interactive
        super.init(frame: .zero)
        mapView.translatesAutoresizingMaskIntoConstraints = false
        mapView.delegate = self
        mapView.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat)
        mapView.pointOfInterestFilter = .excludingAll
        mapView.showsCompass = interactive
        mapView.register(JourneyPinView.self, forAnnotationViewWithReuseIdentifier: JourneyPinView.reuseIdentifier)
        mapView.register(JourneyLegChipView.self, forAnnotationViewWithReuseIdentifier: JourneyLegChipView.reuseIdentifier)
        mapView.register(CompanionPinView.self, forAnnotationViewWithReuseIdentifier: CompanionPinView.reuseIdentifier)
        if interactive {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapBackground))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            mapView.addGestureRecognizer(tap)
        } else {
            mapView.isScrollEnabled = false
            mapView.isZoomEnabled = false
            mapView.isRotateEnabled = false
            mapView.isPitchEnabled = false
        }
        addSubview(mapView)
        NSLayoutConstraint.activate([
            mapView.topAnchor.constraint(equalTo: topAnchor),
            mapView.leadingAnchor.constraint(equalTo: leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: trailingAnchor),
            mapView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func updateProperties() {
        super.updateProperties()
        render()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A list cell is measured at a provisional size first; refit once it settles.
        if autoFits, bounds.size != fittedSize { needsFit = true }
        if needsFit, bounds.width > 0, bounds.height > 0, !markers.isEmpty {
            fittedSize = bounds.size
            fitAll(animated: false)
        }
    }

    func fitAll(animated: Bool) {
        needsFit = false
        fit(model.markers(date: date).map(\.place), animated: animated)
    }

    private var trackPoints: [TrackPoint] {
        guard showsTrack else { return [] }
        return FootprintRecorder.shared.track(for: model.ledger, within: date.flatMap { FootprintPlan.day($0, in: model.ledger) })
    }

    var trackCoordinates: [CLLocationCoordinate2D] {
        trackPoints.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
    }

    func fit(_ places: [Place], animated: Bool) {
        fit(coordinates: places.map(\.mapCoordinate) + trackCoordinates, animated: animated)
    }

    func fit(coordinates: [CLLocationCoordinate2D], animated: Bool) {
        guard let rect = JourneyMapCamera.rect(for: coordinates), bounds.width > 0 else { return }
        // MapKit adds its safe area on top of edgePadding; chromeInsets are measured from the view edges.
        let safe = mapView.safeAreaInsets
        let padding = UIEdgeInsets(top: max(Spacing.m, chromeInsets.top - safe.top), left: max(Spacing.m, chromeInsets.left - safe.left),
                                   bottom: max(Spacing.m, chromeInsets.bottom - safe.bottom), right: max(Spacing.m, chromeInsets.right - safe.right))
        mapView.setVisibleMapRect(rect, edgePadding: padding, animated: animated)
    }

    private func render() {
        let overview = date == nil
        markers = model.markers(date: date, ideas: showsIdeas, expenses: showsExpenses)
        let nextMarkers = Dictionary(markers.map { marker in
            let annotation = JourneyMarkerAnnotation(marker: marker, overview: overview)
            return (annotation.key, markerAnnotations[annotation.key] ?? annotation)
        }, uniquingKeysWith: { first, _ in first })
        let day = date.flatMap(model.day)
        var nextLines: [String: JourneyLegLine] = [:]
        var nextLegs: [String: JourneyLegAnnotation] = [:]
        for leg in day?.legs ?? [] {
            guard let start = leg.from.place, let end = leg.to.place else { continue }
            let key = "\(leg.preferenceKey)|\(leg.transport?.rawValue ?? "")"
            let line = lines[key] ?? {
                let line = JourneyLegLine(coordinates: [start.mapCoordinate, end.mapCoordinate], count: 2)
                line.isTransport = leg.transport != nil
                line.key = key
                return line
            }()
            nextLines[key] = line
            guard leg.transport == nil, interactive || (day?.legs.count ?? 0) <= 2,
                  let mode = model.mode(leg), let seconds = model.estimate(leg)?.times[mode] else { continue }
            let chip = JourneyLegAnnotation(leg: leg, coordinate: start.mapMidpoint(to: end),
                                            text: String(localized: "About \(TravelModeStyle.duration(seconds))"), symbol: TravelModeStyle.symbol(mode))
            nextLegs[chip.key] = legAnnotations[chip.key] ?? chip
        }
        renderTrack()
        renderCompanions()
        mapView.removeOverlays(lines.filter { nextLines[$0.key] == nil }.map(\.value))
        mapView.addOverlays(nextLines.filter { lines[$0.key] == nil }.map(\.value), level: .aboveRoads)
        mapView.removeAnnotations(markerAnnotations.filter { nextMarkers[$0.key] == nil }.map(\.value)
                                  + legAnnotations.filter { nextLegs[$0.key] == nil }.map(\.value))
        mapView.addAnnotations(nextMarkers.filter { markerAnnotations[$0.key] == nil }.map(\.value)
                               + nextLegs.filter { legAnnotations[$0.key] == nil }.map(\.value))
        let moved = Set(markerAnnotations.values.map(\.marker.id)) != Set(nextMarkers.values.map(\.marker.id))
        lines = nextLines
        legAnnotations = nextLegs
        markerAnnotations = nextMarkers
        if autoFits, moved { needsFit = true; setNeedsLayout() }
        refreshViews()
    }

    private func renderTrack() {
        let points = trackPoints
        let key = points.count > 1 ? points.last.map { "\(date ?? "")|\(points.count)|\($0.latitude)|\($0.longitude)" } : nil
        guard key != trackLine?.key else { return }
        if let trackLine { mapView.removeOverlay(trackLine) }
        mapView.removeAnnotations(trackEnds)
        trackEnds = []
        trackLine = key.flatMap { key in
            guard let first = points.first?.at, let last = points.last?.at else { return nil }
            // A day reads by clock time; the whole trip by progress, since clock colours would repeat every day.
            let coloring: TrackColoring = date != nil || first >= last ? .clock(HomePicker.zone(of: model.ledger)) : .span(DateInterval(start: first, end: last))
            let samples = TrackSmoothing.smooth(points.map(TrackSample.init))
            let line = FootprintTrackLine(samples: samples, coloring: coloring)
            line.key = key
            trackEnds = TrackEndpointAnnotation.pair([samples], coloring: coloring)
            return line
        }
        if let trackLine { mapView.addOverlay(trackLine, level: .aboveRoads) }
        mapView.addAnnotations(trackEnds)
    }

    var companionCoordinates: [CLLocationCoordinate2D] { companionAnnotations.values.map(\.coordinate) }

    private func renderCompanions() {
        let companions = showsCompanions ? CompanionLocations.shared.companions(in: model.ledger.id) : []
        var next: [EntityID: CompanionAnnotation] = [:]
        for companion in companions {
            guard let fix = companion.fix else { continue }
            let annotation = companionAnnotations[companion.id] ?? CompanionAnnotation(companion, fix: fix)
            annotation.companion = companion
            annotation.coordinate = CLLocationCoordinate2D(latitude: fix.latitude, longitude: fix.longitude)
            next[companion.id] = annotation
        }
        mapView.removeAnnotations(companionAnnotations.filter { next[$0.key] == nil }.map(\.value))
        mapView.addAnnotations(next.filter { companionAnnotations[$0.key] == nil }.map(\.value))
        companionAnnotations = next
    }

    private func refreshViews() {
        for annotation in mapView.annotations {
            guard let view = mapView.view(for: annotation) else { continue }
            configure(view, for: annotation)
        }
    }

    private func configure(_ view: MKAnnotationView, for annotation: MKAnnotation) {
        if let companion = annotation as? CompanionAnnotation, let view = view as? CompanionPinView {
            return view.configure(companion.companion, locating: CompanionLocations.shared.locating[companion.deviceId] == .waiting)
        }
        if let chip = annotation as? JourneyLegAnnotation, let view = view as? JourneyLegChipView {
            view.configure(text: chip.text, symbol: chip.symbol, menu: interactive ? JourneyLegMenu.uiMenu(model: model, leg: chip.leg) : nil)
            view.accessibilityIdentifier = "journey-map-leg-\(chip.leg.id)"
            return
        }
        guard let view = view as? JourneyPinView else { return }
        let members = (annotation as? MKClusterAnnotation)?.memberAnnotations.compactMap { $0 as? JourneyMarkerAnnotation }
            ?? [annotation as? JourneyMarkerAnnotation].compactMap { $0 }
        let markers = members.map(\.marker)
        guard let first = markers.first else { return }
        let selections = markers.flatMap(\.selections)
        let picked = selection.map(selections.contains) ?? false
        let title = !interactive ? nil : markers.count > 1 ? String(localized: "\(markers.count) places") : first.place.name
        view.configure(content(for: markers), selected: picked, title: title)
        view.isAccessibilityElement = interactive
        view.accessibilityLabel = markers.map(\.label).joined(separator: ", ")
        view.accessibilityIdentifier = "journey-pin-\(first.place.id)"
    }

    private func content(for markers: [JourneyMapMarker]) -> JourneyPinContent {
        let events = markers.flatMap(\.events)
        if date == nil, let badge = model.dayBadges(events) { return .text(badge) }
        let numbers = Array(Set(events.compactMap(\.number))).sorted()
        if numbers.count == 1, markers.count == 1, let number = numbers.first { return .number(number) }
        if !numbers.isEmpty { return .text(numbers.map(String.init).joined(separator: "·")) }
        let count = markers.reduce(0) { $0 + $1.selections.count }
        if let event = events.first {
            return .symbol(PlanStyle.symbol(for: event.plan.kind), event.plan.kind == .lodging ? .kin : .accent, count: count)
        }
        if markers.contains(where: { !$0.ideas.isEmpty }) { return .symbol("star.fill", .kin, count: count) }
        let category = markers.flatMap(\.expenses).first?.category
        return .symbol(CategoryStyle.symbol(for: category), CategoryStyle.color(for: category), count: count)
    }

    @objc private func tapBackground() { onPick([]) }
}

extension JourneyMapView: MKMapViewDelegate {
    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        if annotation is CompanionAnnotation {
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: CompanionPinView.reuseIdentifier, for: annotation)
            configure(view, for: annotation)
            return view
        }
        if annotation is TrackEndpointAnnotation {
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: TrackEndpointView.reuseIdentifier)
                ?? TrackEndpointView(annotation: annotation, reuseIdentifier: TrackEndpointView.reuseIdentifier)
            view.annotation = annotation
            return view
        }
        if annotation is JourneyLegAnnotation {
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: JourneyLegChipView.reuseIdentifier, for: annotation)
            configure(view, for: annotation)
            return view
        }
        guard annotation is JourneyMarkerAnnotation || annotation is MKClusterAnnotation else { return nil }
        let view = mapView.dequeueReusableAnnotationView(withIdentifier: JourneyPinView.reuseIdentifier, for: annotation)
        view.clusteringIdentifier = annotation is JourneyMarkerAnnotation ? "journey" : nil
        configure(view, for: annotation)
        return view
    }

    func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView, calloutAccessoryControlTapped control: UIControl) {
        guard let companion = view.annotation as? CompanionAnnotation, let pin = view as? CompanionPinView else { return }
        onCompanionAction(companion.deviceId, control === pin.locateButton ? .locate : .directions)
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        if let track = overlay as? FootprintTrackLine { return TrackGradient.renderer(for: track, width: 4) }
        guard let line = overlay as? JourneyLegLine else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKPolylineRenderer(polyline: line)
        renderer.strokeColor = line.isTransport ? .secondaryLabel : .accent
        renderer.lineWidth = 2.5
        renderer.lineCap = .round
        renderer.lineDashPattern = line.isTransport ? [2, 6] : [6, 5]
        return renderer
    }

    func mapView(_ mapView: MKMapView, clusterAnnotationForMemberAnnotations memberAnnotations: [MKAnnotation]) -> MKClusterAnnotation {
        let cluster = MKClusterAnnotation(memberAnnotations: memberAnnotations)
        cluster.title = String(localized: "\(memberAnnotations.count) places")
        cluster.subtitle = nil
        return cluster
    }

    func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
        mapView.deselectAnnotation(annotation, animated: false)
        guard interactive else { return }
        if let cluster = annotation as? MKClusterAnnotation {
            onPick(cluster.memberAnnotations.compactMap { ($0 as? JourneyMarkerAnnotation)?.marker.selections }.flatMap { $0 })
        } else if let marker = annotation as? JourneyMarkerAnnotation {
            onPick(marker.marker.selections)
        }
    }
}

extension JourneyMapView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view, current !== mapView {
            if current is MKAnnotationView { return false }
            view = current.superview
        }
        return true
    }
}

final class FootprintTrackLine: TimedTrackLine {
    var key = ""
}

enum CompanionAction { case locate, directions }
