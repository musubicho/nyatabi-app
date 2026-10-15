import GRDB
import LedgerDomain
import LedgerPersistence
import MapKit
import SwiftUI
import UIKit

final class MapPinAnnotation: NSObject, MKAnnotation {
    let pin: LedgerPersistence.MapPin

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: pin.place.latitude, longitude: pin.place.longitude)
    }

    var title: String? { MapPinAnnotation.amountLabel(for: pin) }
    var subtitle: String? { pin.place.name }

    init(pin: LedgerPersistence.MapPin) {
        self.pin = pin
    }

    static func amountLabel(for pin: LedgerPersistence.MapPin) -> String {
        if let total = pin.total { return total.formatted }
        let currencies = Set(pin.expenses.map(\.currency))
        guard let currency = currencies.count == 1 ? currencies.first : nil else {
            return pin.expenses.first.map { Money(minor: $0.totalMinor, currency: $0.currency).formatted } ?? ""
        }
        return Money(minor: pin.expenses.reduce(0) { $0 + $1.totalMinor }, currency: currency).formatted
    }
}

final class LedgerMapViewController: UIViewController {
    private let ledgerId: EntityID
    private let initialPlaceId: EntityID?
    private var didSelectInitialPlace = false
    private let mapView = MKMapView()
    private let emptyView = UIView()
    private var previewHost: UIHostingController<MapPreviewCard>?
    private var pinsById: [EntityID: LedgerPersistence.MapPin] = [:]
    private var selectedPinId: EntityID?
    private var observation: AnyDatabaseCancellable?
    private var didFitInitialPins = false
    private var latestPins: [LedgerPersistence.MapPin] = []
    private var isApplyingDiff = false
    private var myParticipantId: EntityID?

    init(ledgerId: EntityID, initialPlaceId: EntityID? = nil) {
        self.ledgerId = ledgerId
        self.initialPlaceId = initialPlaceId
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Expense Map")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureMapView()
        configureEmptyView()
        loadMyParticipant()
        observe()
    }

    private func loadMyParticipant() {
        let store = AppServices.store
        myParticipantId = try? store.writer.read { db in
            try Member.filter(Column("ledgerId") == ledgerId.description && Column("actorId") == store.actorId.description)
                .fetchOne(db)?.participantId
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        attemptInitialFit()
    }

    private func configureMapView() {
        mapView.translatesAutoresizingMaskIntoConstraints = false
        mapView.delegate = self
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleMapTap))
        tap.cancelsTouchesInView = false
        mapView.addGestureRecognizer(tap)
        view.addSubview(mapView)
        NSLayoutConstraint.activate([
            mapView.topAnchor.constraint(equalTo: view.topAnchor),
            mapView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            mapView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func configureEmptyView() {
        let image = UIImageView(image: UIImage(named: "state-map"))
        image.contentMode = .scaleAspectFit
        let label = UILabel()
        label.text = String(localized: "No expenses with places yet. Mention the store or branch when recording and Musubi will find the location.")
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = .secondaryLabel
        label.font = .appPreferredFont(forTextStyle: .subheadline)
        let stack = UIStackView(arrangedSubviews: [image, label])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Spacing.m
        stack.translatesAutoresizingMaskIntoConstraints = false
        emptyView.backgroundColor = .cardBackground
        emptyView.layer.cornerRadius = Spacing.radius
        emptyView.layer.cornerCurve = .continuous
        emptyView.isHidden = true
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        emptyView.addSubview(stack)
        view.addSubview(emptyView)
        NSLayoutConstraint.activate([
            image.widthAnchor.constraint(equalToConstant: 120),
            image.heightAnchor.constraint(equalToConstant: 120),
            stack.topAnchor.constraint(equalTo: emptyView.topAnchor, constant: Spacing.xl),
            stack.bottomAnchor.constraint(equalTo: emptyView.bottomAnchor, constant: -Spacing.xl),
            stack.leadingAnchor.constraint(equalTo: emptyView.leadingAnchor, constant: Spacing.l),
            stack.trailingAnchor.constraint(equalTo: emptyView.trailingAnchor, constant: -Spacing.l),
            emptyView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 32),
            emptyView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -32),
        ])
    }

    private func fetchRates() -> (currency: String?, rates: [String: Decimal]) {
        let store = AppServices.store
        return (try? store.writer.read { db in
            let currency = try Ledger.fetchOne(db, key: ledgerId.description)?.settlementCurrency
            let rates = Dictionary(uniqueKeysWithValues: try LedgerStore.fetchRates(db, ledgerId: ledgerId).map { ($0.currency, $0.rate) })
            return (currency, rates)
        }) ?? (nil, [:])
    }

    private func observe() {
        let store = AppServices.store
        observation = store.observeMapPins(ledgerId: ledgerId).start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] pins in
            self?.apply(pins)
        }
    }

    private func apply(_ pins: [LedgerPersistence.MapPin]) {
        let newById = Dictionary(uniqueKeysWithValues: pins.map { ($0.id, $0) })
        let existingAnnotations = mapView.annotations.compactMap { $0 as? MapPinAnnotation }
        let existingById = Dictionary(uniqueKeysWithValues: existingAnnotations.map { ($0.pin.id, $0) })

        let removed = existingAnnotations.filter { newById[$0.pin.id] == nil }
        let added = pins.filter { existingById[$0.id] == nil }.map(MapPinAnnotation.init)
        let changed = pins.compactMap { pin -> MapPinAnnotation? in
            guard let existing = existingById[pin.id], existing.pin != pin else { return nil }
            return MapPinAnnotation(pin: pin)
        }
        let changedIds = Set(changed.map { $0.pin.id })

        isApplyingDiff = true
        if !removed.isEmpty { mapView.removeAnnotations(removed) }
        if !changedIds.isEmpty {
            mapView.removeAnnotations(existingAnnotations.filter { changedIds.contains($0.pin.id) })
        }
        let toAdd = added + changed
        if !toAdd.isEmpty { mapView.addAnnotations(toAdd) }
        isApplyingDiff = false

        pinsById = newById
        latestPins = pins
        emptyView.isHidden = !pins.isEmpty

        if !didSelectInitialPlace, let initialPlaceId, let initialPin = pinsById[initialPlaceId] {
            didSelectInitialPlace = true
            didFitInitialPins = true
            selectedPinId = initialPlaceId
            mapView.setRegion(
                MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: initialPin.place.latitude, longitude: initialPin.place.longitude),
                    latitudinalMeters: 500, longitudinalMeters: 500
                ),
                animated: false
            )
        }
        attemptInitialFit()

        if let selectedPinId {
            if let pin = pinsById[selectedPinId] {
                let isSelected = mapView.selectedAnnotations.contains { ($0 as? MapPinAnnotation)?.pin.id == selectedPinId }
                if isSelected {
                    showPreview(for: pin)
                } else if let annotation = mapView.annotations.compactMap({ $0 as? MapPinAnnotation }).first(where: { $0.pin.id == selectedPinId }) {
                    mapView.selectAnnotation(annotation, animated: false)
                }
            } else {
                self.selectedPinId = nil
                hidePreview()
            }
        }
    }

    private func attemptInitialFit() {
        guard !didFitInitialPins, !latestPins.isEmpty, view.bounds.width > 0, view.bounds.height > 0 else { return }
        didFitInitialPins = true
        fit(latestPins)
    }

    private func fit(_ pins: [LedgerPersistence.MapPin]) {
        if pins.count == 1, let pin = pins.first {
            let region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: pin.place.latitude, longitude: pin.place.longitude),
                latitudinalMeters: 500, longitudinalMeters: 500
            )
            mapView.setRegion(region, animated: false)
            return
        }
        var mapRect = MKMapRect.null
        for annotation in mapView.annotations {
            let point = MKMapPoint(annotation.coordinate)
            mapRect = mapRect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
        }
        guard !mapRect.isNull else { return }
        let padding = UIEdgeInsets(
            top: view.safeAreaInsets.top + 40, left: 50,
            bottom: view.safeAreaInsets.bottom + 100, right: 50
        )
        mapView.setVisibleMapRect(mapRect, edgePadding: padding, animated: false)
    }

    @objc private func handleMapTap(_ gesture: UITapGestureRecognizer) {
        for annotation in mapView.selectedAnnotations {
            mapView.deselectAnnotation(annotation, animated: true)
        }
    }

    private func showPreview(for pin: LedgerPersistence.MapPin) {
        let (settlementCurrency, rates) = fetchRates()
        let card = MapPreviewCard(pin: pin, settlementCurrency: settlementCurrency, rates: rates, myParticipantId: myParticipantId) { [weak self] expenseId in
            guard let self else { return }
            navigationController?.pushViewController(ExpenseDetailViewController(expenseId: expenseId, myParticipantId: myParticipantId), animated: true)
        }
        if let previewHost {
            previewHost.rootView = card
        } else {
            let host = UIHostingController(rootView: card)
            host.view.backgroundColor = .clear
            addChild(host)
            host.view.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(host.view)
            NSLayoutConstraint.activate([
                host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                host.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            ])
            host.didMove(toParent: self)
            previewHost = host
        }
    }

    private func hidePreview() {
        guard let previewHost else { return }
        previewHost.willMove(toParent: nil)
        previewHost.view.removeFromSuperview()
        previewHost.removeFromParent()
        self.previewHost = nil
    }
}

extension LedgerMapViewController: MKMapViewDelegate {
    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        if let cluster = annotation as? MKClusterAnnotation {
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: "cluster") as? MKMarkerAnnotationView
                ?? MKMarkerAnnotationView(annotation: cluster, reuseIdentifier: "cluster")
            view.annotation = cluster
            view.markerTintColor = .systemGray
            view.canShowCallout = false
            return view
        }
        guard let pinAnnotation = annotation as? MapPinAnnotation else { return nil }
        let view = mapView.dequeueReusableAnnotationView(withIdentifier: "pin") as? MKMarkerAnnotationView
            ?? MKMarkerAnnotationView(annotation: pinAnnotation, reuseIdentifier: "pin")
        view.annotation = pinAnnotation
        view.canShowCallout = false
        view.clusteringIdentifier = "place"
        view.markerTintColor = UIColor.accent.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        view.glyphImage = MusubiIcon.uiImage(for: CategoryStyle.symbol(for: pinAnnotation.pin.dominantCategory))?
            .withRenderingMode(.alwaysTemplate)
        view.glyphText = pinAnnotation.pin.expenseCount > 1 ? "\(pinAnnotation.pin.expenseCount)" : nil
        return view
    }

    func mapView(_ mapView: MKMapView, clusterAnnotationForMemberAnnotations memberAnnotations: [MKAnnotation]) -> MKClusterAnnotation {
        let cluster = MKClusterAnnotation(memberAnnotations: memberAnnotations)
        let pins = memberAnnotations.compactMap { ($0 as? MapPinAnnotation)?.pin }
        let totals = pins.compactMap(\.total)
        if totals.count == pins.count, let currency = totals.first?.currency, totals.allSatisfy({ $0.currency == currency }) {
            cluster.title = Money(minor: totals.reduce(0) { $0 + $1.minor }, currency: currency).formatted
        } else {
            cluster.title = String(localized: "\(pins.count) places")
        }
        return cluster
    }

    func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
        if let cluster = annotation as? MKClusterAnnotation {
            mapView.showAnnotations(cluster.memberAnnotations, animated: true)
            return
        }
        guard let pinAnnotation = annotation as? MapPinAnnotation else { return }
        selectedPinId = pinAnnotation.pin.id
        showPreview(for: pinAnnotation.pin)
    }

    func mapView(_ mapView: MKMapView, didDeselect annotation: MKAnnotation) {
        guard !isApplyingDiff, annotation is MapPinAnnotation else { return }
        selectedPinId = nil
        hidePreview()
    }
}
