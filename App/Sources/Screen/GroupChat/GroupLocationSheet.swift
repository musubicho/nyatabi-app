import CoreLocation
import LedgerDomain
import LedgerPersistence
import MapKit
import UIKit

final class GroupLocationSheet: UIViewController, @preconcurrency CLLocationManagerDelegate {
    enum LiveOption: CaseIterable {
        case quarterHour, hour, today

        var title: String {
            switch self {
            case .quarterHour: String(localized: "15 minutes")
            case .hour: String(localized: "1 hour")
            case .today: String(localized: "Until end of today")
            }
        }

        func expiry(from now: Date, calendar: Calendar = .current) -> Date {
            switch self {
            case .quarterHour: now.addingTimeInterval(15 * 60)
            case .hour: now.addingTimeInterval(60 * 60)
            case .today: calendar.date(bySettingHour: 23, minute: 59, second: 59, of: now) ?? now
            }
        }
    }

    private let ledgerId: EntityID
    private let onSend: (GroupPoint) -> Void
    private let onShare: @MainActor (Date) async throws -> Void
    private let manager = CLLocationManager()
    private let mapView = MKMapView()
    private let progress = UIActivityIndicatorView(style: .medium)
    private var chips: [(LiveOption, UIButton)] = []
    private lazy var current = GroupLocationCard(symbol: "location", title: String(localized: "Send Current Location")) { [weak self] in self?.sendCurrent() }
    private lazy var live = GroupLocationCard(symbol: "location", tint: .kin, title: String(localized: "Share Live Location"), trailing: progress,
                                              footer: GroupChipFlow(chips.map(\.1)))
    private lazy var place = GroupLocationCard(symbol: "mappin", title: String(localized: "Choose a Place"), trailing: Self.chevron()) { [weak self] in
        self?.choosePlace()
    }
    private lazy var settings = GroupLocationCard(symbol: nil, title: String(localized: "Location Access Is Off"), trailing: settingsButton)
    private let settingsButton = UIButton.capsule(.tint)
    private var fix: CLLocation?
    private var timedOut = false
    private var timeout: Task<Void, Never>?
    private var connection: Task<Void, Never>?
    private var visible = false
    private var sharing = false
    private lazy var stack = UIStackView(arrangedSubviews: [mapView, settings, current, live, place])

    var fittingDetent: UISheetPresentationController.Detent {
        .custom(identifier: .init("group-location-fit")) { [weak self] context in
            guard let self else { return nil }
            return min(context.maximumDetentValue, fittingHeight)
        }
    }

    private var fittingHeight: CGFloat {
        loadViewIfNeeded()
        let width = max(view.bounds.width, presentingViewController?.view.bounds.width ?? 0) - Spacing.l * 2
        let content = stack.systemLayoutSizeFitting(CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
                                                    withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        let bar = max(view.safeAreaInsets.top, navigationController?.navigationBar.sizeThatFits(CGSize(width: width, height: 0)).height ?? 0)
        return bar + Spacing.s + content + Spacing.xl
    }

    init(ledgerId: EntityID, onSend: @escaping (GroupPoint) -> Void, onShare: @escaping @MainActor (Date) async throws -> Void) {
        self.ledgerId = ledgerId
        self.onSend = onSend
        self.onShare = onShare
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Location")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        chips = LiveOption.allCases.map { option in
            let button = UIButton.capsule(.neutral)
            button.configuration?.title = option.title
            button.addAction(UIAction { [weak self] _ in self?.share(option) }, for: .primaryActionTriggered)
            return (option, button)
        }
        progress.hidesWhenStopped = true
        live.subtitle = String(localized: "Group members follow you on the map")
        settings.subtitle = String(localized: "Allow location to send where you are.")
        settingsButton.configuration?.title = String(localized: "Open Settings")
        settingsButton.setContentHuggingPriority(.required, for: .horizontal)
        settingsButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        settingsButton.addAction(UIAction { _ in
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }, for: .primaryActionTriggered)
        current.accessibilityIdentifier = "group-location-current"
        place.accessibilityIdentifier = "group-location-place"
        configureMap()
        layout()
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.delegate = self
        refresh()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        visible = true
        let changes = AppServices.group.connectionChanges()
        connection?.cancel()
        connection = Task { [weak self] in
            for await _ in changes { self?.refresh() }
        }
        refresh()
        startLocating()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        navigationController?.sheetPresentationController?.invalidateDetents()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        visible = false
        connection?.cancel()
        connection = nil
        manager.stopUpdatingLocation()
    }

    private func configureMap() {
        mapView.showsUserLocation = false
        mapView.isScrollEnabled = false
        mapView.isZoomEnabled = false
        mapView.isRotateEnabled = false
        mapView.isPitchEnabled = false
        mapView.pointOfInterestFilter = .excludingAll
        mapView.layer.cornerRadius = Spacing.radius
        mapView.layer.cornerCurve = .continuous
        mapView.clipsToBounds = true
        mapView.isAccessibilityElement = false
        mapView.heightAnchor.constraint(equalToConstant: 170).isActive = true
    }

    private func layout() {
        stack.axis = .vertical
        stack.spacing = Spacing.m
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Spacing.s),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Spacing.xl),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: Spacing.l),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -Spacing.l),
        ])
        setContentScrollView(scroll, for: .top)
    }

    private static func chevron() -> UIView {
        let view = UIImageView(image: UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)))
        view.tintColor = .tertiaryLabel
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentCompressionResistancePriority(.required, for: .horizontal)
        return view
    }

    private var denied: Bool { manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted }

    private func startLocating() {
        guard visible else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            mapView.showsUserLocation = true
            manager.startUpdatingLocation()
            if fix == nil, timeout == nil { armTimeout() }
        default:
            manager.stopUpdatingLocation()
            timeout?.cancel()
            timeout = nil
        }
        refresh()
    }

    private func armTimeout() {
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard let self, fix == nil else { return }
            timedOut = true
            refresh()
        }
    }

    private func refresh() {
        guard isViewLoaded else { return }
        let online = AppServices.group.isConnected
        if settings.isHidden != !denied {
            settings.isHidden = !denied
            navigationController?.sheetPresentationController?.animateChanges {
                navigationController?.sheetPresentationController?.invalidateDetents()
            }
        }
        current.isEnabled = !denied && fix != nil
        current.subtitle = if denied {
            nil
        } else if let fix {
            GroupLocationText.accuracy(fix.horizontalAccuracy)
        } else if timedOut {
            String(localized: "Location unavailable")
        } else {
            String(localized: "Locating…")
        }
        live.isEnabled = !denied
        live.subtitle = online || denied ? String(localized: "Group members follow you on the map") : String(localized: "Needs an internet connection")
        let now = Date()
        for (option, chip) in chips {
            chip.isEnabled = !denied && online && !sharing && option.expiry(from: now) > now.addingTimeInterval(60)
        }
    }

    private func sendCurrent() {
        guard let fix, !denied else { return }
        onSend(GroupPoint(lat: fix.coordinate.latitude, lng: fix.coordinate.longitude, accuracy: fix.horizontalAccuracy))
    }

    private func share(_ option: LiveOption) {
        guard !sharing else { return }
        let expiresAt = option.expiry(from: Date())
        sharing = true
        progress.startAnimating()
        refresh()
        Task { [weak self] in
            do {
                try await self?.onShare(expiresAt)
            } catch {
                Toast.show(String(localized: "Couldn't share live location"), detail: NetworkFailure.message(error), style: .failure)
            }
            self?.sharing = false
            self?.progress.stopAnimating()
            self?.refresh()
        }
    }

    private func choosePlace() {
        let center = fix ?? manager.location
        let region = center.map { MKCoordinateRegion(center: $0.coordinate, latitudinalMeters: 1_000, longitudinalMeters: 1_000) }
        weak var chooser: PlaceChooserViewController?
        let controller = PlaceChooserViewController(query: "", coordinate: nil, region: region, ledgerId: ledgerId, startRegion: nil, search: { hint in
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = hint.name
            request.resultTypes = [.pointOfInterest, .address]
            if let region = chooser?.visibleRegion { request.region = region }
            let items = try? await MKLocalSearch(request: request).start().mapItems
            return (items ?? []).compactMap(PlaceSearch.makeCandidate)
        }, onSelect: { _ in }, onCancel: { [weak self] in self?.dismiss(animated: true) }, selectionLimit: 1, onFinish: { [weak self] places in
            guard let place = places.first else { return }
            self?.onSend(GroupPoint(lat: place.latitude, lng: place.longitude, name: place.name, address: place.address,
                                    providerId: place.providerId, provider: place.provider))
        })
        chooser = controller
        present(controller, animated: true)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        startLocating()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last(where: { CLLocationCoordinate2DIsValid($0.coordinate) && $0.horizontalAccuracy >= 0
            && $0.horizontalAccuracy <= 100_000 && abs($0.timestamp.timeIntervalSinceNow) <= 60 }) else { return }
        if fix == nil {
            mapView.setRegion(MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 600, longitudinalMeters: 600), animated: false)
        } else {
            mapView.setCenter(location.coordinate, animated: true)
        }
        fix = location
        timedOut = false
        timeout?.cancel()
        timeout = nil
        refresh()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        refresh()
    }
}
