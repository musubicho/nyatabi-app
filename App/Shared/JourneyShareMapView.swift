import LedgerDomain
import MapKit
import UIKit

final class JourneyShareMapView: UIView, MKMapViewDelegate {
    private let map = MKMapView()
    private var needsFit = false
    var onDay: ((String) -> Void)?

    init(interactive: Bool) {
        super.init(frame: .zero)
        map.delegate = self
        map.isUserInteractionEnabled = interactive
        map.isPitchEnabled = false
        map.isRotateEnabled = interactive
        map.translatesAutoresizingMaskIntoConstraints = false
        addSubview(map)
        NSLayoutConstraint.activate([
            map.topAnchor.constraint(equalTo: topAnchor), map.bottomAnchor.constraint(equalTo: bottomAnchor),
            map.leadingAnchor.constraint(equalTo: leadingAnchor), map.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        if !interactive {
            let caption = UILabel()
            caption.text = String(localized: "View Map")
            caption.font = .preferredFont(forTextStyle: .caption1)
            caption.adjustsFontForContentSizeCategory = true
            caption.translatesAutoresizingMaskIntoConstraints = false
            let badge = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
            badge.layer.cornerRadius = 12
            badge.clipsToBounds = true
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.contentView.addSubview(caption)
            addSubview(badge)
            NSLayoutConstraint.activate([
                badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), badge.topAnchor.constraint(equalTo: topAnchor, constant: 12),
                caption.topAnchor.constraint(equalTo: badge.contentView.topAnchor, constant: 7),
                caption.bottomAnchor.constraint(equalTo: badge.contentView.bottomAnchor, constant: -7),
                caption.leadingAnchor.constraint(equalTo: badge.contentView.leadingAnchor, constant: 10),
                caption.trailingAnchor.constraint(equalTo: badge.contentView.trailingAnchor, constant: -10),
            ])
            isUserInteractionEnabled = false
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    static func color(_ day: Int) -> UIColor {
        let colors: [UIColor] = [.systemRed, .systemTeal, .systemIndigo, .systemOrange, .systemPurple, .systemGreen]
        return colors[max(0, day - 1) % colors.count]
    }

    func apply(days: [JourneyMapDay], overview: Bool, dayNumbers: [String: Int]) {
        map.removeAnnotations(map.annotations); map.removeOverlays(map.overlays)
        for day in days {
            let number = dayNumbers[day.date] ?? 1
            let stops = overview ? Array(day.located.prefix(1)) : day.located
            for event in stops {
                guard let place = event.place else { continue }
                let pin = JourneySharePin()
                pin.coordinate = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
                pin.title = overview ? String(localized: "Day \(number)") : event.plan.title
                pin.subtitle = overview ? JourneySharePageController.dateLabel(day.date) : place.name
                pin.glyph = overview ? String(number) : event.number.map(String.init)
                pin.day = overview ? day.date : nil
                pin.color = Self.color(number)
                map.addAnnotation(pin)
            }
            for leg in day.legs {
                guard let from = leg.from.place, let to = leg.to.place else { continue }
                var coordinates = [CLLocationCoordinate2D(latitude: from.latitude, longitude: from.longitude),
                                   CLLocationCoordinate2D(latitude: to.latitude, longitude: to.longitude)]
                let line = JourneyShareLine(coordinates: &coordinates, count: coordinates.count)
                line.color = Self.color(number)
                map.addOverlay(line)
            }
        }
        needsFit = true
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard needsFit, bounds.width > 0, bounds.height > 0 else { return }
        needsFit = false
        var rect = MKMapRect.null
        for pin in map.annotations {
            let point = MKMapPoint(pin.coordinate)
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
        }
        for line in map.overlays { rect = rect.union(line.boundingMapRect) }
        guard !rect.isNull else { return }
        if rect.width < 1500 { rect = rect.insetBy(dx: -1500, dy: -1500) }
        map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 52, left: 36, bottom: 40, right: 36), animated: false)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard let pin = annotation as? JourneySharePin else { return nil }
        let view = (mapView.dequeueReusableAnnotationView(withIdentifier: "stop") as? MKMarkerAnnotationView)
            ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "stop")
        view.annotation = pin
        view.displayPriority = .required
        view.glyphText = pin.glyph
        view.markerTintColor = pin.color
        view.canShowCallout = true
        view.rightCalloutAccessoryView = pin.day == nil ? UIButton(type: .detailDisclosure) : nil
        return view
    }

    func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
        if let date = (annotation as? JourneySharePin)?.day { onDay?(date) }
    }

    func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView, calloutAccessoryControlTapped control: UIControl) {
        guard let pin = view.annotation else { return }
        let item = MKMapItem(location: CLLocation(latitude: pin.coordinate.latitude, longitude: pin.coordinate.longitude), address: nil)
        item.name = pin.title ?? nil
        item.openInMaps()
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        guard let line = overlay as? JourneyShareLine else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKPolylineRenderer(polyline: line)
        renderer.strokeColor = line.color
        renderer.lineWidth = 2
        renderer.lineDashPattern = [4, 4]
        return renderer
    }
}

final class JourneyShareMapCell: UICollectionViewCell {
    let map = JourneyShareMapView(interactive: false)
    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addSubview(map)
        map.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            map.topAnchor.constraint(equalTo: contentView.topAnchor), map.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            map.leadingAnchor.constraint(equalTo: contentView.leadingAnchor), map.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
        contentView.layer.cornerRadius = 14
        contentView.clipsToBounds = true
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "View Map")
        accessibilityTraits = .button
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

final class JourneyShareMapController: UIViewController {
    var onDay: ((String) -> Void)?
    private let map = JourneyShareMapView(interactive: true)
    init(days: [JourneyMapDay], overview: Bool, dayNumbers: [String: Int]) {
        super.init(nibName: nil, bundle: nil)
        map.apply(days: days, overview: overview, dayNumbers: dayNumbers)
        title = String(localized: "Route Map")
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
    override func loadView() { view = map }
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        map.onDay = { [weak self] date in self?.dismiss(animated: true) { self?.onDay?(date) } }
        let legend = UILabel()
        legend.text = String(localized: "Dashed lines show stop order")
        legend.font = .preferredFont(forTextStyle: .caption1)
        legend.adjustsFontForContentSizeCategory = true
        legend.numberOfLines = 0
        legend.textAlignment = .center
        legend.backgroundColor = .secondarySystemBackground
        legend.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(legend)
        NSLayoutConstraint.activate([
            legend.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            legend.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            legend.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -32),
        ])
    }
}

private final class JourneySharePin: MKPointAnnotation {
    var glyph: String?
    var day: String?
    var color = UIColor.tintColor
}

private final class JourneyShareLine: MKPolyline {
    var color = UIColor.tintColor
}
