import LedgerDomain
import MapKit
import UIKit

final class PlanRouteMapUIView: UIView {
    let mapView = MKMapView()
    let model: PlanRouteModel
    let interactive: Bool
    var fitInsets = UIEdgeInsets(top: Spacing.xl, left: Spacing.xl, bottom: Spacing.xl, right: Spacing.xl) {
        didSet { if fitInsets != oldValue { needsFit = true; setNeedsLayout() } }
    }
    private var needsFit = true
    private var fittedSize = CGSize.zero
    private var stops: [String: PlanRouteStopAnnotation] = [:]
    private var chips: [String: PlanRouteLegAnnotation] = [:]
    private var lines: [String: JourneyLegLine] = [:]

    init(model: PlanRouteModel, interactive: Bool) {
        self.model = model
        self.interactive = interactive
        super.init(frame: .zero)
        mapView.translatesAutoresizingMaskIntoConstraints = false
        mapView.delegate = self
        mapView.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat)
        mapView.pointOfInterestFilter = .excludingAll
        mapView.showsCompass = interactive
        mapView.isUserInteractionEnabled = interactive
        mapView.register(JourneyPinView.self, forAnnotationViewWithReuseIdentifier: JourneyPinView.reuseIdentifier)
        mapView.register(JourneyLegChipView.self, forAnnotationViewWithReuseIdentifier: JourneyLegChipView.reuseIdentifier)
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
        if !interactive, bounds.size != fittedSize { needsFit = true }
        guard needsFit, bounds.width > 0, bounds.height > 0, let rect = JourneyMapCamera.rect(for: stops.values.map(\.coordinate)) else { return }
        needsFit = false
        fittedSize = bounds.size
        // MapKit adds its safe area on top of edgePadding; fitInsets are measured from the view edges.
        let safe = mapView.safeAreaInsets
        let padding = UIEdgeInsets(top: max(Spacing.m, fitInsets.top - safe.top), left: max(Spacing.m, fitInsets.left - safe.left),
                                   bottom: max(Spacing.m, fitInsets.bottom - safe.bottom), right: max(Spacing.m, fitInsets.right - safe.right))
        mapView.setVisibleMapRect(rect, edgePadding: padding, animated: false)
    }

    private func render() {
        let places = model.places
        var nextStops: [String: PlanRouteStopAnnotation] = [:]
        for (index, item) in model.order.enumerated() {
            guard let place = places[item] else { continue }
            let stop = PlanRouteStopAnnotation(number: index + 1, coordinate: place.coordinate, title: model.items[item].title)
            nextStops[stop.key] = stops[stop.key] ?? stop
        }
        var nextLines: [String: JourneyLegLine] = [:]
        var nextChips: [String: PlanRouteLegAnnotation] = [:]
        for leg in model.route.legs {
            guard let start = places[leg.from], let end = places[leg.to] else { continue }
            let key = "\(leg.from)-\(leg.to)|\(start.latitude),\(start.longitude)|\(end.latitude),\(end.longitude)"
            nextLines[key] = lines[key] ?? {
                let line = JourneyLegLine(coordinates: [start.coordinate, end.coordinate], count: 2)
                line.key = key
                return line
            }()
            guard let mode = leg.mode, let seconds = leg.times[mode] else { continue }
            let chip = PlanRouteLegAnnotation(from: leg.from, to: leg.to, coordinate: start.midpoint(to: end), distance: start.distance(to: end),
                                              text: TravelModeStyle.duration(seconds), symbol: TravelModeStyle.symbol(mode))
            nextChips[chip.key] = chips[chip.key] ?? chip
        }
        mapView.removeOverlays(lines.filter { nextLines[$0.key] == nil }.map(\.value))
        mapView.addOverlays(nextLines.filter { lines[$0.key] == nil }.map(\.value), level: .aboveRoads)
        mapView.removeAnnotations(stops.filter { nextStops[$0.key] == nil }.map(\.value) + chips.filter { nextChips[$0.key] == nil }.map(\.value))
        mapView.addAnnotations(nextStops.filter { stops[$0.key] == nil }.map(\.value) + nextChips.filter { chips[$0.key] == nil }.map(\.value))
        if Set(stops.keys) != Set(nextStops.keys) { needsFit = true; setNeedsLayout() }
        stops = nextStops
        chips = nextChips
        lines = nextLines
    }

    private func menu(for chip: PlanRouteLegAnnotation) -> UIMenu {
        UIMenu(children: [UIDeferredMenuElement.uncached { [weak model] completion in
            guard let model, let index = model.route.legs.firstIndex(where: { $0.from == chip.from && $0.to == chip.to }) else { return completion([]) }
            let leg = model.route.legs[index]
            completion(TravelLeg.modesToRequest(distance: chip.distance).map { mode in
                let seconds = leg.times[mode]
                return UIAction(title: TravelModeStyle.name(mode), subtitle: seconds.map(TravelModeStyle.duration) ?? String(localized: "No route"),
                                image: MusubiIcon.uiImage(for: TravelModeStyle.symbol(mode)), attributes: seconds == nil ? .disabled : [],
                                state: mode == leg.mode ? .on : .off) { _ in model.choose(mode, leg: index) }
            })
        }])
    }
}

extension PlanRouteMapUIView: MKMapViewDelegate {
    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        if let chip = annotation as? PlanRouteLegAnnotation {
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: JourneyLegChipView.reuseIdentifier, for: annotation)
            (view as? JourneyLegChipView)?.configure(text: chip.text, symbol: chip.symbol, menu: interactive ? menu(for: chip) : nil)
            view.accessibilityIdentifier = "plan-route-leg-\(chip.from)-\(chip.to)"
            return view
        }
        guard let stop = annotation as? PlanRouteStopAnnotation else { return nil }
        let view = mapView.dequeueReusableAnnotationView(withIdentifier: JourneyPinView.reuseIdentifier, for: annotation)
        (view as? JourneyPinView)?.configure(.number(stop.number), selected: false, title: interactive ? stop.title : nil)
        view.isAccessibilityElement = interactive
        view.accessibilityLabel = stop.title
        view.accessibilityIdentifier = "plan-route-stop-\(stop.number)"
        return view
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        guard let line = overlay as? JourneyLegLine else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKPolylineRenderer(polyline: line)
        renderer.strokeColor = .accent
        renderer.lineWidth = 2.5
        renderer.lineCap = .round
        renderer.lineDashPattern = [6, 5]
        return renderer
    }

    func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
        mapView.deselectAnnotation(annotation, animated: false)
    }
}

final class PlanRouteStopAnnotation: NSObject, MKAnnotation {
    let number: Int
    let coordinate: CLLocationCoordinate2D
    let title: String?
    let key: String

    init(number: Int, coordinate: CLLocationCoordinate2D, title: String) {
        self.number = number
        self.coordinate = coordinate
        self.title = title
        key = "\(number)|\(coordinate.latitude),\(coordinate.longitude)|\(title)"
    }
}

final class PlanRouteLegAnnotation: NSObject, MKAnnotation {
    let from: Int
    let to: Int
    let coordinate: CLLocationCoordinate2D
    let distance: CLLocationDistance
    let text: String
    let symbol: String
    let key: String

    init(from: Int, to: Int, coordinate: CLLocationCoordinate2D, distance: CLLocationDistance, text: String, symbol: String) {
        self.from = from
        self.to = to
        self.coordinate = coordinate
        self.distance = distance
        self.text = text
        self.symbol = symbol
        key = "\(from)-\(to)|\(coordinate.latitude),\(coordinate.longitude)|\(text)|\(symbol)"
    }
}

final class PlanRouteMapViewController: UIViewController {
    private let map: PlanRouteMapUIView

    init(model: PlanRouteModel) {
        map = PlanRouteMapUIView(model: model, interactive: true)
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Route")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func loadView() { view = map }
}
