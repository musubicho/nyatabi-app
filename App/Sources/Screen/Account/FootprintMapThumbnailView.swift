import LedgerDomain
import MapKit
import UIKit

private final class FootprintThumbnailLine: MKPolyline {
    var trip = false
}

final class FootprintMapThumbnailView: UIView, MKMapViewDelegate {
    private let mapView = MKMapView()
    private var segments: [TrackSegment] = []
    private var cities: [GeoPoint] = []
    private var needsFit = true
    private var fittedSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        mapView.delegate = self
        mapView.isUserInteractionEnabled = false
        mapView.isAccessibilityElement = false
        mapView.accessibilityElementsHidden = true
        mapView.pointOfInterestFilter = .excludingAll
        mapView.showsCompass = false
        mapView.showsScale = false
        mapView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mapView)
        NSLayoutConstraint.activate([
            mapView.topAnchor.constraint(equalTo: topAnchor),
            mapView.leadingAnchor.constraint(equalTo: leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: trailingAnchor),
            mapView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        clipsToBounds = true
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(segments: [TrackSegment], cities: [GeoPoint]) {
        guard self.segments != segments || self.cities != cities else { return }
        self.segments = segments
        self.cities = cities
        mapView.removeOverlays(mapView.overlays)
        mapView.removeAnnotations(mapView.annotations)
        for segment in segments where segment.points.count > 1 {
            let coordinates = segment.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            let line = FootprintThumbnailLine(coordinates: coordinates, count: coordinates.count)
            line.trip = segment.trip
            mapView.addOverlay(line)
        }
        let stops = cities + segments.filter { $0.points.count == 1 }.flatMap(\.points)
        mapView.addAnnotations(stops.map { point in
            let annotation = MKPointAnnotation()
            annotation.coordinate = CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
            return annotation
        })
        needsFit = true
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, needsFit || fittedSize != bounds.size else { return }
        needsFit = false
        fittedSize = bounds.size
        let points = segments.flatMap(\.points) + cities
        guard let first = points.first else {
            mapView.setVisibleMapRect(.world, animated: false)
            return
        }
        let rect = points.reduce(MKMapRect.null) { rect, point in
            let point = MKMapPoint(CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude))
            return rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
        }
        let minimum = 2_000 * MKMapPointsPerMeterAtLatitude(first.latitude)
        let fitted = MKMapRect(x: rect.midX - max(rect.width, minimum) / 2, y: rect.midY - max(rect.height, minimum) / 2,
                              width: max(rect.width, minimum), height: max(rect.height, minimum))
        mapView.setVisibleMapRect(fitted, edgePadding: UIEdgeInsets(top: 52, left: 24, bottom: 24, right: 24), animated: false)
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        guard let line = overlay as? FootprintThumbnailLine else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKPolylineRenderer(polyline: line)
        renderer.strokeColor = line.trip ? .tintColor : .kin
        renderer.lineWidth = line.trip ? 3 : 2
        renderer.lineCap = .round
        renderer.lineJoin = .round
        return renderer
    }
}
