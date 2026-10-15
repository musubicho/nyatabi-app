import AppDiagnostics
import CoreLocation
import LedgerDomain
import LedgerPersistence
import MapKit
import SwiftUI
import UIKit

final class PlaceChooserViewController: UIViewController {
    private let initialQuery: String
    private let initialCoordinate: CLLocationCoordinate2D?
    private let initialRegion: MKCoordinateRegion?
    private let ledgerId: EntityID?
    private let startRegion: (() async -> MKCoordinateRegion?)?
    private let search: (PlaceHint) async -> [Candidate]
    private let onSelect: (Candidate) -> Void
    private let onCancel: () -> Void
    private let onFinish: (([Candidate]) -> Void)?
    private let attachedPlaces: [Candidate]
    private let requiresConfirmation: Bool
    private let model = PlaceChooserModel()
    private let mapView = MKMapView()
    private let pin = UIImageView(image: MusubiIcon.uiImage(for: "mappin"))
    private let closeButton = UIButton(configuration: .glass())
    private let locateButton = UIButton(configuration: .glass())
    private let drawer = PlaceDrawerView()
    private let locationManager = CLLocationManager()
    private lazy var panel = PlaceChooserPanelController(
        model: model,
        onNearby: { [weak self] in self?.chooseNearby($0) },
        onUse: { [weak self] in
            guard let self else { return }
            if requiresConfirmation { confirmPin() } else { usePin() }
        },
        onRemove: { [weak self] in self?.removeSelection($0) },
        onDone: { [weak self] in self?.done() })
    private var searchField: UISearchTextField { panel.searchField }
    private var searchTask: Task<Void, Never>?
    private lazy var keyboardBottom = drawer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -Spacing.s)
    private lazy var frozenBottom = drawer.bottomAnchor.constraint(equalTo: view.bottomAnchor)
    private var lookupTask: Task<Void, Never>?
    private var resultAnnotations: [MKPointAnnotation] = []
    private var attachedAnnotations: [MKPointAnnotation] = []
    private var selectedAnnotations: [MKPointAnnotation] = []
    private var centersOnUser = false
    private var movingToNearby = false
    private var finishing = false
    var visibleRegion: MKCoordinateRegion { mapView.region }

    init(query: String, coordinate: CLLocationCoordinate2D?, region: MKCoordinateRegion?, ledgerId: EntityID? = nil,
         startRegion: (() async -> MKCoordinateRegion?)?, search: @escaping (PlaceHint) async -> [Candidate],
         onSelect: @escaping (Candidate) -> Void, onCancel: @escaping () -> Void,
         selectionLimit: Int? = nil, attachedPlaces: [Candidate] = [], onFinish: (([Candidate]) -> Void)? = nil, requiresConfirmation: Bool = false) {
        initialQuery = query
        initialCoordinate = coordinate
        initialRegion = region
        self.ledgerId = ledgerId
        self.startRegion = startRegion
        self.search = search
        self.onSelect = onSelect
        self.onCancel = onCancel
        self.onFinish = onFinish
        self.attachedPlaces = attachedPlaces
        self.requiresConfirmation = requiresConfirmation
        model.selectionLimit = onFinish == nil ? nil : selectionLimit ?? 1
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        if requiresConfirmation { setUpConfirmation() }
        if onFinish != nil { mapView.selectableMapFeatures = [.pointsOfInterest] }
        mapView.delegate = self
        // MapKit registers the map for the status bar scroll edge effect and offers no switch to turn it off.
        for interaction in mapView.interactions where NSStringFromClass(type(of: interaction)) == "_UIScrollEdgeEffectViewInteraction" {
            mapView.removeInteraction(interaction)
        }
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

        pin.layer.shadowColor = UIColor.black.cgColor
        pin.layer.shadowOpacity = 0.2
        pin.layer.shadowRadius = 2
        pin.layer.shadowOffset = CGSize(width: 0, height: 1)
        pin.isAccessibilityElement = false

        for (button, glyph) in [(closeButton, "xmark"), (locateButton, "location.fill")] {
            button.configuration?.image = MusubiIcon.glyph(for: glyph, side: 17)
            button.configuration?.cornerStyle = .capsule
            button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 13, leading: 13, bottom: 13, trailing: 13)
        }
        closeButton.tintColor = .label
        closeButton.accessibilityLabel = String(localized: "Close")
        closeButton.accessibilityIdentifier = "place-close"
        closeButton.addAction(UIAction { [weak self] _ in self?.finish { [weak self] in self?.onCancel() } }, for: .primaryActionTriggered)
        locateButton.tintColor = .accent
        locateButton.accessibilityLabel = String(localized: "Show My Location")
        locateButton.addAction(UIAction { [weak self] _ in self?.locate() }, for: .primaryActionTriggered)

        for subview in [mapView, pin, closeButton, locateButton, drawer] as [UIView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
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
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Spacing.s),
            closeButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Spacing.l),
            locateButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Spacing.l),
            locateButton.bottomAnchor.constraint(equalTo: drawer.topAnchor, constant: -Spacing.m),
            drawer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Spacing.s),
            drawer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Spacing.s),
            keyboardBottom,
            drawer.topAnchor.constraint(greaterThanOrEqualTo: closeButton.bottomAnchor, constant: Spacing.m),
        ])
        view.keyboardLayoutGuide.usesBottomSafeArea = false

        setUpPanel()
        loadSuggestions()
        if initialQuery.trimmingCharacters(in: .whitespaces).isEmpty { enterPinMode() } else { searchField.text = initialQuery; runSearch(initialQuery) }
        updateSelections()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        frozenBottom.isActive = false
        keyboardBottom.isActive = true
    }

    // The keyboard guide follows the keyboard in window space, so while the cover slides down it rises inside the view and drags the drawer off the map.
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        frozenBottom.constant = drawer.frame.maxY - view.bounds.height
        keyboardBottom.isActive = false
        frozenBottom.isActive = true
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        searchTask?.cancel()
        lookupTask?.cancel()
    }

    private func setUpPanel() {
        panel.onPick = { [weak self] in self?.pick($0) }
        panel.onPinMode = { [weak self] in self?.searchField.text = ""; self?.searchField.resignFirstResponder(); self?.enterPinMode() }
        panel.onCompactHeight = { [weak self] in self?.drawer.compactHeight = $0 }
        addChild(panel)
        panel.view.translatesAutoresizingMaskIntoConstraints = false
        drawer.contentView.addSubview(panel.view)
        NSLayoutConstraint.activate([
            panel.view.topAnchor.constraint(equalTo: drawer.contentView.topAnchor),
            panel.view.leadingAnchor.constraint(equalTo: drawer.contentView.leadingAnchor),
            panel.view.trailingAnchor.constraint(equalTo: drawer.contentView.trailingAnchor),
            panel.view.bottomAnchor.constraint(equalTo: drawer.contentView.bottomAnchor),
        ])
        panel.didMove(toParent: self)
        drawer.scrollView = panel.scrollView
        drawer.onDetentChange = { [weak self] detent in
            self?.panel.glass = detent != .tall
            self?.locateButton.isHidden = detent == .tall
        }
        searchField.delegate = self
        searchField.addAction(UIAction { [weak self] _ in self?.queryChanged() }, for: .editingChanged)
        searchField.addAction(UIAction { [weak self] _ in self?.beganEditing() }, for: .editingDidBegin)
        searchField.addAction(UIAction { [weak self] _ in self?.endedEditing() }, for: .editingDidEnd)
    }

    private func setDetent(_ detent: PlaceDrawerView.Detent) {
        drawer.detents = model.mode == .pin ? [.compact] : PlaceDrawerView.Detent.allCases
        drawer.setDetent(detent, animated: view.window != nil)
    }

    private func loadSuggestions() {
        let suggestions = PlaceSearch.suggestions(ledgerId: ledgerId)
        model.tripTitle = suggestions.title
        model.trip = suggestions.trip
        model.recent = suggestions.recent
    }

    private func beganEditing() {
        if searchField.text?.isEmpty != false {
            searchTask?.cancel()
            model.mode = .suggestions
            pin.isHidden = true
        }
        setDetent(.tall)
    }

    private func endedEditing() {
        guard !finishing else { return }
        if searchField.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false { enterPinMode() }
        else if drawer.detent == .tall { setDetent(.medium) }
    }

    private func queryChanged() {
        let text = searchField.text ?? ""
        searchTask?.cancel()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            model.loading = false
            mapView.removeAnnotations(resultAnnotations)
            resultAnnotations = []
            model.results = []
            model.mode = searchField.isFirstResponder ? .suggestions : .pin
            return
        }
        runSearch(text, after: .milliseconds(400))
    }

    private func runSearch(_ text: String, after delay: Duration? = nil) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return enterPinMode() }
        searchTask?.cancel()
        lookupTask?.cancel()
        searchTask = Task { [weak self] in
            if let delay { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self else { return }
            model.loading = true
            if model.mode != .results { model.mode = .searching }
            pin.isHidden = true
            let results = await search(PlaceHint(name: query))
            guard !Task.isCancelled else { return }
            show(results)
        }
    }

    private func show(_ results: [Candidate]) {
        model.loading = false
        model.results = results
        model.mode = results.isEmpty ? .empty : .results
        if !searchField.isFirstResponder { setDetent(.medium) }
        mapView.removeAnnotations(resultAnnotations)
        resultAnnotations = results.map { candidate in
            let annotation = MKPointAnnotation()
            annotation.coordinate = candidate.coordinate
            annotation.title = candidate.name
            return annotation
        }
        mapView.addAnnotations(resultAnnotations)
        guard !resultAnnotations.isEmpty else { return }
        view.layoutIfNeeded()
        let safe = mapView.safeAreaInsets
        let covered = min(view.bounds.height - drawer.frame.minY, view.bounds.height * 0.55)
        let padding = UIEdgeInsets(top: max(Spacing.m, closeButton.frame.maxY + Spacing.l - safe.top), left: Spacing.xl,
                                   bottom: max(Spacing.m, covered + Spacing.l - safe.bottom), right: Spacing.xl)
        let rect = resultAnnotations.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: MKMapSize(width: 1, height: 1))) }
        let minimum = MKMapPointsPerMeterAtLatitude(resultAnnotations[0].coordinate.latitude) * 400
        mapView.setVisibleMapRect(rect.insetBy(dx: -max(rect.width * 0.1, minimum), dy: -max(rect.height * 0.1, minimum)),
                                  edgePadding: padding, animated: view.window != nil)
    }

    private func enterPinMode() {
        searchTask?.cancel()
        mapView.removeAnnotations(resultAnnotations)
        resultAnnotations = []
        model.results = []
        model.loading = false
        model.mode = .pin
        model.added = false
        pin.isHidden = false
        setDetent(.compact)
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
            if !model.nameEdited, model.chosenNearby == nil { model.name = item?.name ?? (model.multi ? String(localized: "Pinned spot") : "") }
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
        mapView.setCenter(place.coordinate, animated: true)
    }

    private func usePin() {
        let name = model.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let chosen = model.chosenNearby, chosen.name == name { return pick(chosen) }
        let center = mapView.centerCoordinate
        pick(Candidate(name: name, address: model.address, latitude: center.latitude, longitude: center.longitude))
    }

    private func setUpConfirmation() {
        title = String(localized: "Change Location")
        closeButton.isHidden = true
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.finish { [weak self] in self?.onCancel() }
        })
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "checkmark"), primaryAction: UIAction { [weak self] _ in self?.confirmPin() })
        navigationItem.rightBarButtonItem?.style = .done
        navigationItem.rightBarButtonItem?.accessibilityLabel = String(localized: "Done")
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "place-confirm"
    }

    private func confirmPin() {
        let center = mapView.centerCoordinate
        let name = model.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = Candidate(name: name.isEmpty ? String(localized: "Pinned spot") : name, address: model.address, latitude: center.latitude, longitude: center.longitude)
        finish { [weak self] in self?.onSelect(candidate) }
    }

    private func pick(_ place: Candidate) {
        if requiresConfirmation {
            searchField.text = ""
            searchField.resignFirstResponder()
            enterPinMode()
            lookupTask?.cancel()
            chooseNearby(place)
            return
        }
        guard model.multi else { return finish { [weak self] in self?.onSelect(place) } }
        if let index = model.selected.firstIndex(where: { $0.representsSamePlace(as: place) }) { return removeSelection(index) }
        addSelection(place)
    }

    private func addSelection(_ place: Candidate) {
        guard (try? MessageAttachments(places: [place])) != nil else { return }
        guard !attachedPlaces.contains(where: { $0.representsSamePlace(as: place) }) else {
            Toast.show(String(localized: "\(place.name) is already attached."))
            return
        }
        let limit = model.selectionLimit ?? 1
        guard model.selected.count < limit else {
            Toast.show(String(localized: "You can add up to \(limit) places."))
            return
        }
        model.selected.append(place)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        updateSelections()
        if model.mode == .pin {
            model.added = true
            model.nameEdited = false
            pin.isHidden = true
        }
    }

    private func removeSelection(_ index: Int) {
        guard model.selected.indices.contains(index) else { return }
        model.selected.remove(at: index)
        if model.mode == .pin { model.added = false; pin.isHidden = false }
        updateSelections()
    }

    private func done() {
        guard !model.selected.isEmpty else { return }
        let places = model.selected
        finish { [weak self] in self?.onFinish?(places) }
    }

    private func finish(_ action: @escaping () -> Void) {
        guard !finishing else { return }
        finishing = true
        searchTask?.cancel()
        lookupTask?.cancel()
        action()
    }

    private func updateSelections() {
        mapView.removeAnnotations(attachedAnnotations + selectedAnnotations)
        let annotation = { (place: Candidate) in
            let annotation = MKPointAnnotation()
            annotation.coordinate = place.coordinate
            annotation.title = place.name
            return annotation
        }
        attachedAnnotations = attachedPlaces.map(annotation)
        selectedAnnotations = model.selected.map(annotation)
        mapView.addAnnotations(attachedAnnotations + selectedAnnotations)
    }
}

extension PlaceChooserViewController {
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
        if model.mode != .pin { searchField.text = ""; searchField.resignFirstResponder(); enterPinMode() }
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
        if let feature = annotation as? MKMapFeatureAnnotation, model.multi {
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
        guard let point = annotation as? MKPointAnnotation else { return }
        if let index = selectedAnnotations.firstIndex(of: point) { return removeSelection(index) }
        guard let index = resultAnnotations.firstIndex(of: point), model.results.indices.contains(index) else { return }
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
