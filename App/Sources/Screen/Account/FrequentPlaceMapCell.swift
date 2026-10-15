import LedgerDomain
import MapKit
import UIKit

final class FrequentPlaceMapCell: UICollectionViewListCell, MKMapViewDelegate {
    private let mapView = MKMapView()
    private var place: FrequentPlace?
    private var needsFit = false
    private var fittedSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        mapView.delegate = self
        mapView.isUserInteractionEnabled = false
        mapView.accessibilityElementsHidden = true
        mapView.pointOfInterestFilter = .excludingAll
        mapView.showsCompass = false
        let label = UILabel()
        label.text = String(localized: "Change Location")
        label.font = .appPreferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .tintColor
        label.numberOfLines = 0
        for view in [mapView, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
        }
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            mapView.topAnchor.constraint(equalTo: contentView.topAnchor),
            mapView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            mapView.heightAnchor.constraint(equalToConstant: 180),
            label.topAnchor.constraint(equalTo: mapView.bottomAnchor, constant: Spacing.m),
            label.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Spacing.m),
        ])
        isAccessibilityElement = true
        accessibilityLabel = label.text
        accessibilityTraits = .button
        accessibilityIdentifier = "frequent-place-location"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func update(_ next: FrequentPlace) {
        guard place?.center != next.center || place?.radius != next.radius else { return }
        place = next
        mapView.removeAnnotations(mapView.annotations)
        mapView.removeOverlays(mapView.overlays)
        let coordinate = CLLocationCoordinate2D(latitude: next.center.latitude, longitude: next.center.longitude)
        let pin = MKPointAnnotation()
        pin.coordinate = coordinate
        mapView.addAnnotation(pin)
        mapView.addOverlay(MKCircle(center: coordinate, radius: next.radius))
        needsFit = true
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let place, mapView.bounds.width > 0, needsFit || fittedSize != mapView.bounds.size else { return }
        needsFit = false
        fittedSize = mapView.bounds.size
        let center = CLLocationCoordinate2D(latitude: place.center.latitude, longitude: place.center.longitude)
        let span = max(1_200, place.radius * 5)
        mapView.setRegion(MKCoordinateRegion(center: center, latitudinalMeters: span, longitudinalMeters: span), animated: false)
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        let renderer = MKCircleRenderer(overlay: overlay)
        renderer.fillColor = UIColor.tintColor.withAlphaComponent(0.12)
        renderer.strokeColor = .tintColor
        renderer.lineWidth = 2
        return renderer
    }
}
