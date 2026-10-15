import CoreLocation
import LedgerDomain
import LedgerPersistence
import MapKit
import UIKit

final class GroupPlaceMapViewController: UIViewController, MKMapViewDelegate {
    private let point: GroupPoint
    private let ledgerId: EntityID
    private let mapView = MKMapView()
    private let directions = UIButton(configuration: .prominentGlass())

    init(point: GroupPoint, ledgerId: EntityID) {
        self.point = point
        self.ledgerId = ledgerId
        super.init(nibName: nil, bundle: nil)
        title = point.name.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Location")
        navigationItem.subtitle = point.address.flatMap { $0.isEmpty ? nil : $0 } ?? point.accuracy.map(GroupLocationText.accuracy)
        navigationItem.largeTitleDisplayMode = .never
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        let coordinate = CLLocationCoordinate2D(latitude: point.lat, longitude: point.lng)
        mapView.delegate = self
        mapView.showsUserLocation = [.authorizedWhenInUse, .authorizedAlways].contains(CLLocationManager().authorizationStatus)
        mapView.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: "place")
        let annotation = MKPointAnnotation()
        annotation.coordinate = coordinate
        mapView.addAnnotation(annotation)
        mapView.setRegion(MKCoordinateRegion(center: coordinate, latitudinalMeters: 800, longitudinalMeters: 800), animated: false)
        mapView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(mapView)

        directions.configuration?.title = String(localized: "Directions")
        directions.configuration?.image = MusubiIcon.glyph(for: "arrow.triangle.turn.up.right.diamond.fill", side: 17)
        directions.configuration?.imagePadding = Spacing.s
        directions.configuration?.cornerStyle = .capsule
        directions.accessibilityIdentifier = "group-location-directions"
        directions.showDirections { [weak self] in self?.route }
        directions.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(directions)

        NSLayoutConstraint.activate([
            mapView.topAnchor.constraint(equalTo: view.topAnchor),
            mapView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mapView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            directions.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Spacing.l),
            directions.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Spacing.m),
        ])
    }

    private var route: MapsDirections {
        let now = Date()
        let place = Place(id: EntityID(), ledgerId: ledgerId, name: title ?? "", address: point.address, latitude: point.lat, longitude: point.lng,
                          provider: point.provider ?? "group", providerId: point.providerId, createdAt: now, updatedAt: now)
        return MapsDirections(destination: place)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard annotation is MKPointAnnotation,
              let view = mapView.dequeueReusableAnnotationView(withIdentifier: "place", for: annotation) as? MKMarkerAnnotationView else { return nil }
        view.markerTintColor = .accent
        view.glyphImage = MusubiIcon.glyph(for: "mappin", side: 18)
        view.canShowCallout = false
        return view
    }
}
