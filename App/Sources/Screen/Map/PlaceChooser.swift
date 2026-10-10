import AppDiagnostics
import CoreLocation
import LedgerDomain
import LedgerPersistence
import MapKit
import SwiftUI
import UIKit

struct PlaceResultsSheet: View {
    var initialHint: PlaceHint
    var initialCoordinate: CLLocationCoordinate2D?
    var initialRegion: MKCoordinateRegion? = nil
    var startRegion: (() async -> MKCoordinateRegion?)? = nil
    var search: (PlaceHint) async -> [Candidate]
    var onSelect: (Candidate) -> Void

    var body: some View {
        PlaceChooserRepresentable(initialHint: initialHint, initialCoordinate: initialCoordinate, initialRegion: initialRegion,
                                  startRegion: startRegion, search: search, onSelect: onSelect)
            .ignoresSafeArea()
    }
}

private struct PlaceChooserRepresentable: UIViewControllerRepresentable {
    var initialHint: PlaceHint
    var initialCoordinate: CLLocationCoordinate2D?
    var initialRegion: MKCoordinateRegion?
    var startRegion: (() async -> MKCoordinateRegion?)?
    var search: (PlaceHint) async -> [Candidate]
    var onSelect: (Candidate) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UINavigationController {
        let query = initialHint.address?.isEmpty == false ? initialHint.address! :
            [initialHint.name, initialHint.branch, initialHint.area].compactMap { $0 }.joined(separator: " ")
        let chooser = PlaceChooserViewController(query: query, coordinate: initialCoordinate, region: initialRegion, startRegion: startRegion, search: search,
                                                 onSelect: { candidate in onSelect(candidate); dismiss() }, onCancel: { dismiss() })
        return UINavigationController(rootViewController: chooser)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

final class PlaceChooserViewController: UIViewController {
    private let initialQuery: String
    private let initialCoordinate: CLLocationCoordinate2D?
    private let initialRegion: MKCoordinateRegion?
    private let startRegion: (() async -> MKCoordinateRegion?)?
    private let search: (PlaceHint) async -> [Candidate]
    private let onSelect: (Candidate) -> Void
    private let onCancel: () -> Void
    private let onFinish: (([Candidate]) -> Void)?
    private let attachedPlaces: [Candidate]
    private let model = PlaceChooserModel()
    private let mapView = MKMapView()
    private let searchField = UISearchTextField()
    private let searchBar = UIVisualEffectView(effect: UIGlassEffect())
    private let panelBackground = UIVisualEffectView(effect: UIGlassEffect())
    private let pin = UIImageView(image: MusubiIcon.uiImage(for: "mappin"))
    private let locateButton = UIButton(configuration: .glass())
    private let locationManager = CLLocationManager()
    private lazy var panel = UIHostingController(rootView: PlaceChooserPanel(
        model: model,
        onPick: { [weak self] in self?.pick($0) },
        onPinMode: { [weak self] in self?.enterPinMode() },
        onNearby: { [weak self] in self?.chooseNearby($0) },
        onUse: { [weak self] in self?.usePin() },
        onRemove: { [weak self] in self?.removeSelection($0) }))
    private var searchTask: Task<Void, Never>?
    private var lookupTask: Task<Void, Never>?
    private var resultAnnotations: [MKPointAnnotation] = []
    private var attachedAnnotations: [MKPointAnnotation] = []
    private var selectedAnnotations: [MKPointAnnotation] = []
    private var doneButton: UIBarButtonItem?
    private var centersOnUser = false
    private var movingToNearby = false
    var visibleRegion: MKCoordinateRegion { mapView.region }

    init(query: String, coordinate: CLLocationCoordinate2D?, region: MKCoordinateRegion?, startRegion: (() async -> MKCoordinateRegion?)?,
         search: @escaping (PlaceHint) async -> [Candidate],
         onSelect: @escaping (Candidate) -> Void, onCancel: @escaping () -> Void,
         selectionLimit: Int? = nil, attachedPlaces: [Candidate] = [], onFinish: (([Candidate]) -> Void)? = nil) {
        initialQuery = query
        initialCoordinate = coordinate
        initialRegion = region
        self.startRegion = startRegion
        self.search = search
        self.onSelect = onSelect
        self.onCancel = onCancel
        self.onFinish = onFinish
        self.attachedPlaces = attachedPlaces
        model.selectionLimit = selectionLimit
        super.init(nibName: nil, bundle: nil)
        title = onFinish == nil ? String(localized: "Choose Place") : String(localized: "Choose Places")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.onCancel() })
        close.accessibilityLabel = String(localized: "Close")
        navigationItem.leftBarButtonItem = close
        if onFinish != nil {
            let done = UIBarButtonItem(image: UIImage(systemName: "checkmark"), primaryAction: UIAction { [weak self] _ in
                guard let self, !model.selected.isEmpty else { return }
                onFinish?(model.selected)
            })
            done.style = .prominent
            done.isEnabled = false
            done.accessibilityIdentifier = "place-done"
            doneButton = done
            navigationItem.rightBarButtonItem = done
            mapView.selectableMapFeatures = [.pointsOfInterest]
        }

        mapView.delegate = self
        mapView.pointOfInterestFilter = onFinish == nil ? .excludingAll : .includingAll
        mapView.register(JourneyPinView.self, forAnnotationViewWithReuseIdentifier: JourneyPinView.reuseIdentifier)
        if let initialCoordinate {
            mapView.setRegion(MKCoordinateRegion(center: initialCoordinate, latitudinalMeters: 1_000, longitudinalMeters: 1_000), animated: false)
        } else if let initialRegion {
            mapView.setRegion(initialRegion, animated: false)
        } else if let startRegion {
            Task { [weak self] in
                guard let region = await startRegion(), let self, model.mode == .pin else { return }
                mapView.setRegion(region, animated: false)
            }
        }

        searchField.placeholder = String(localized: "Store, address, or city")
        searchField.text = initialQuery
        searchField.returnKeyType = .search
        searchField.backgroundColor = .clear
        searchField.borderStyle = .none
        searchField.accessibilityLabel = String(localized: "Place search keywords")
        searchField.accessibilityIdentifier = "place-search"
        searchField.delegate = self
        searchField.addAction(UIAction { [weak self] _ in
            if self?.searchField.text?.isEmpty == true { self?.enterPinMode() }
        }, for: .editingChanged)
        searchBar.cornerConfiguration = .capsule()
        searchBar.contentView.addSubview(searchField)

        pin.layer.shadowColor = UIColor.black.cgColor
        pin.layer.shadowOpacity = 0.2
        pin.layer.shadowRadius = 2
        pin.layer.shadowOffset = CGSize(width: 0, height: 1)
        pin.isAccessibilityElement = false

        locateButton.configuration?.image = MusubiIcon.glyph(for: "location.fill", side: 17)
        locateButton.configuration?.cornerStyle = .capsule
        locateButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)
        locateButton.tintColor = .accent
        locateButton.accessibilityLabel = String(localized: "Show My Location")
        locateButton.addAction(UIAction { [weak self] _ in self?.locate() }, for: .primaryActionTriggered)

        panelBackground.cornerConfiguration = .uniformCorners(radius: .fixed(32))
        panelBackground.clipsToBounds = true
        addChild(panel)
        panel.sizingOptions = .intrinsicContentSize
        panel.view.backgroundColor = .clear
        panelBackground.contentView.addSubview(panel.view)
        panel.didMove(toParent: self)

        for subview in [mapView, pin, searchBar, locateButton, panelBackground] as [UIView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        searchField.translatesAutoresizingMaskIntoConstraints = false
        panel.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            mapView.topAnchor.constraint(equalTo: view.topAnchor),
            mapView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mapView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pin.centerXAnchor.constraint(equalTo: mapView.centerXAnchor),
            pin.widthAnchor.constraint(equalToConstant: 44),
            pin.heightAnchor.constraint(equalToConstant: 44),
            // The pin's tip sits at y 37 of the 48 canvas, above the ground ellipse.
            pin.centerYAnchor.constraint(equalTo: mapView.centerYAnchor, constant: -44 * 13 / 48),
            searchBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Spacing.s),
            searchBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Spacing.l),
            searchBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Spacing.l),
            searchBar.heightAnchor.constraint(equalToConstant: 48),
            searchField.leadingAnchor.constraint(equalTo: searchBar.contentView.leadingAnchor, constant: Spacing.m),
            searchField.trailingAnchor.constraint(equalTo: searchBar.contentView.trailingAnchor, constant: -Spacing.m),
            searchField.centerYAnchor.constraint(equalTo: searchBar.contentView.centerYAnchor),
            panelBackground.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Spacing.s),
            panelBackground.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Spacing.s),
            panelBackground.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -Spacing.s),
            panelBackground.heightAnchor.constraint(lessThanOrEqualTo: view.heightAnchor, multiplier: 0.6),
            panelBackground.topAnchor.constraint(greaterThanOrEqualTo: searchBar.bottomAnchor, constant: Spacing.s),
            panel.view.topAnchor.constraint(equalTo: panelBackground.contentView.topAnchor),
            panel.view.leadingAnchor.constraint(equalTo: panelBackground.contentView.leadingAnchor),
            panel.view.trailingAnchor.constraint(equalTo: panelBackground.contentView.trailingAnchor),
            panel.view.bottomAnchor.constraint(equalTo: panelBackground.contentView.bottomAnchor),
            locateButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Spacing.l),
            locateButton.bottomAnchor.constraint(equalTo: panelBackground.topAnchor, constant: -Spacing.m),
        ])
        view.keyboardLayoutGuide.usesBottomSafeArea = false

        if initialQuery.trimmingCharacters(in: .whitespaces).isEmpty { enterPinMode() } else { runSearch(initialQuery) }
        updateSelections()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        searchTask?.cancel()
        lookupTask?.cancel()
    }

    private func runSearch(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return enterPinMode() }
        searchTask?.cancel()
        lookupTask?.cancel()
        model.mode = .searching
        pin.isHidden = true
        searchTask = Task { [weak self] in
            guard let self else { return }
            let results = await search(PlaceHint(name: query))
            guard !Task.isCancelled else { return }
            show(results)
        }
    }

    private func show(_ results: [Candidate]) {
        model.results = results
        model.mode = results.isEmpty ? .empty : .results
        mapView.removeAnnotations(resultAnnotations)
        resultAnnotations = results.map { candidate in
            let annotation = MKPointAnnotation()
            annotation.coordinate = CLLocationCoordinate2D(latitude: candidate.latitude, longitude: candidate.longitude)
            annotation.title = candidate.name
            return annotation
        }
        mapView.addAnnotations(resultAnnotations)
        guard !resultAnnotations.isEmpty else { return }
        view.layoutIfNeeded()
        let safe = mapView.safeAreaInsets
        let padding = UIEdgeInsets(top: max(Spacing.m, searchBar.frame.maxY + Spacing.l - safe.top), left: Spacing.xl,
                                   bottom: max(Spacing.m, view.bounds.height - panelBackground.frame.minY + Spacing.l - safe.bottom), right: Spacing.xl)
        let rect = resultAnnotations.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: MKMapSize(width: 1, height: 1))) }
        let minimum = MKMapPointsPerMeterAtLatitude(resultAnnotations[0].coordinate.latitude) * 400
        mapView.setVisibleMapRect(rect.insetBy(dx: -max(rect.width * 0.1, minimum), dy: -max(rect.height * 0.1, minimum)),
                                  edgePadding: padding, animated: view.window != nil)
    }

    private func enterPinMode() {
        searchTask?.cancel()
        mapView.removeAnnotations(resultAnnotations)
        resultAnnotations = []
        model.mode = .pin
        model.added = false
        pin.isHidden = false
        lookUpCenter()
    }

    private func lookUpCenter() {
        guard model.mode == .pin else { return }
        lookupTask?.cancel()
        let center = mapView.centerCoordinate
        lookupTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let location = CLLocation(latitude: center.latitude, longitude: center.longitude)
            let item = try? await NetworkDiagnostics.measure("maps.reverseGeocode", { try await MKReverseGeocodingRequest(location: location)?.mapItems.first })
            let nearby = try? await NetworkDiagnostics.measure("maps.nearby", { try await MKLocalSearch(request: MKLocalPointsOfInterestRequest(center: center, radius: 150)).start().mapItems })
            guard !Task.isCancelled, let self else { return }
            model.address = item?.address?.fullAddress
            if !model.nameEdited, model.chosenNearby == nil { model.name = item?.name ?? (onFinish == nil ? "" : String(localized: "Pinned spot")) }
            model.nearby = Array((nearby ?? []).compactMap(PlaceSearch.makeCandidate).prefix(6))
        }
    }

    private func chooseNearby(_ place: Candidate) {
        model.chosenNearby = place
        model.name = place.name
        model.address = place.address
        model.nameEdited = false
        model.added = false
        movingToNearby = true
        mapView.setCenter(CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude), animated: true)
    }

    private func usePin() {
        if model.mode == .preview, let place = model.preview { return addSelection(place) }
        let name = model.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let chosen = model.chosenNearby, chosen.name == name { return use(chosen) }
        let center = mapView.centerCoordinate
        use(Candidate(name: name, address: model.address, latitude: center.latitude, longitude: center.longitude))
    }

    private func use(_ place: Candidate) {
        if onFinish != nil { addSelection(place) } else { onSelect(place) }
    }

    private func pick(_ place: Candidate) {
        guard onFinish != nil else { return onSelect(place) }
        lookupTask?.cancel()
        searchField.resignFirstResponder()
        model.preview = place
        model.name = place.name
        model.added = model.selected.contains { $0.representsSamePlace(as: place) }
        model.mode = .preview
        pin.isHidden = true
        mapView.setCenter(CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude), animated: true)
    }

    private func addSelection(_ place: Candidate) {
        guard (try? MessageAttachments(places: [place])) != nil else { return }
        guard !(attachedPlaces + model.selected).contains(where: { $0.representsSamePlace(as: place) }) else {
            Toast.show(String(localized: "\(place.name) is already attached."))
            return
        }
        guard model.selected.count < (model.selectionLimit ?? 1) else { return }
        view.endEditing(true)
        model.selected.append(place)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        updateSelections()
        model.added = true
        if model.mode == .pin {
            model.nameEdited = false
            pin.isHidden = true
        }
    }

    private func removeSelection(_ index: Int) {
        guard model.selected.indices.contains(index) else { return }
        let removed = model.selected.remove(at: index)
        if model.mode == .preview, model.preview.map(removed.representsSamePlace) == true { model.added = false }
        updateSelections()
    }

    private func updateSelections() {
        doneButton?.accessibilityLabel = String(localized: "Add \(model.selected.count) places")
        doneButton?.isEnabled = !model.selected.isEmpty
        mapView.removeAnnotations(attachedAnnotations + selectedAnnotations)
        let annotation = { (place: Candidate) in
            let annotation = MKPointAnnotation()
            annotation.coordinate = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
            annotation.title = place.name
            return annotation
        }
        attachedAnnotations = attachedPlaces.map(annotation)
        selectedAnnotations = model.selected.map(annotation)
        mapView.addAnnotations(attachedAnnotations + selectedAnnotations)
    }

    private func locate() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            centersOnUser = true
            locationManager.requestWhenInUseAuthorization()
            mapView.showsUserLocation = true
        case .authorizedWhenInUse, .authorizedAlways:
            centersOnUser = true
            mapView.showsUserLocation = true
            if let location = mapView.userLocation.location { center(on: location.coordinate) }
        default:
            break
        }
    }

    private func center(on coordinate: CLLocationCoordinate2D) {
        centersOnUser = false
        if model.mode != .pin { searchField.text = ""; enterPinMode() }
        mapView.setRegion(MKCoordinateRegion(center: coordinate, latitudinalMeters: 800, longitudinalMeters: 800), animated: true)
    }
}

extension PlaceChooserViewController: MKMapViewDelegate {
    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard let point = annotation as? MKPointAnnotation else { return nil }
        let content: JourneyPinContent
        let selected = selectedAnnotations.firstIndex(of: point)
        if attachedAnnotations.contains(point) {
            content = .symbol("mappin", .secondaryLabel, count: 0)
        } else if let index = selected ?? resultAnnotations.firstIndex(of: point) {
            content = .number(index + 1)
        } else {
            return nil
        }
        let view = mapView.dequeueReusableAnnotationView(withIdentifier: JourneyPinView.reuseIdentifier, for: annotation)
        (view as? JourneyPinView)?.configure(content, selected: selected != nil, title: point.title)
        view.accessibilityLabel = point.title
        return view
    }

    func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
        mapView.deselectAnnotation(annotation, animated: false)
        if let feature = annotation as? MKMapFeatureAnnotation, onFinish != nil {
            lookupTask?.cancel()
            lookupTask = Task { [weak self] in
                do {
                    let item = try await MKMapItemRequest(mapFeatureAnnotation: feature).mapItem
                    guard !Task.isCancelled, let place = PlaceSearch.makeCandidate(item) else { return }
                    self?.pick(place)
                } catch {
                    guard !Task.isCancelled else { return }
                    Toast.show(String(localized: "Couldn't load this place. Try again or choose it on the map."), style: .failure)
                }
            }
            return
        }
        guard let point = annotation as? MKPointAnnotation, let index = resultAnnotations.firstIndex(of: point),
              model.results.indices.contains(index) else { return }
        pick(model.results[index])
    }

    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        if movingToNearby { movingToNearby = false; return }
        model.chosenNearby = nil
        if model.mode == .pin {
            model.added = false
            pin.isHidden = false
        }
        lookUpCenter()
    }

    func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
        guard centersOnUser, let coordinate = userLocation.location?.coordinate else { return }
        center(on: coordinate)
    }
}

extension PlaceChooserViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        runSearch(textField.text ?? "")
        return true
    }
}
