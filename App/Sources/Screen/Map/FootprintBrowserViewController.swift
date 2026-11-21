import LedgerDomain
import LedgerPersistence
import MapKit
import UIKit

final class FootprintBrowserViewController: UIViewController {
    enum Scope: Equatable {
        case overview
        case city(String)
        case day(String, String, String)

        var cityID: String? {
            switch self {
            case .overview: nil
            case .city(let id), .day(let id, _, _): id
            }
        }
    }

    let recorder = FootprintRecorder.shared
    let recognition = FootprintRecognition.shared
    let mapView = MKMapView()
    var panel: FootprintBrowserPanelController
    let panelNavigationController: UINavigationController
    let sheetGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    let rangeButton = UIButton(configuration: .glass())
    let fitButton = UIButton(configuration: .glass())
    let rangeBar = UIScrollView()
    let rangeStack = UIStackView()
    private var hasAppeared = false
    var trips: [FootprintTrip] = []
    var rangeTrack: [TrackSegment] = []
    var rangeMeters: Double?
    var rangeTrackKey: String?
    var rangeTask: Task<Void, Never>?
    var fitsRangeOnLoad = false
    var tileOverlay: FootprintTileOverlay?
    var tileRenderer: MKTileOverlayRenderer?
    var highlightKey: String?
    var renderedChips: [FootprintRangeChip] = []
    var renderedChipRange: FootprintRange?
    var scope: Scope {
        get { panel.scope }
        set { panel.scope = newValue }
    }
    var range = FootprintRange.all
    var rangeInterval: DateInterval? { range.interval(now: .now, calendar: .current) }
    var data: FootprintBrowserData
    var expandedStay: String? {
        get { panel.expandedStay }
        set { panel.expandedStay = newValue }
    }
    var coveredHeight: CGFloat = 0
    var fitButtonBottom: NSLayoutConstraint!
    var closing = false
    var dayPoints: [TrackPoint] = []
    var dayAssessments: [FootprintAssessment] = []
    var daySegments: [TrackSegment] = []
    var loadedRevision: String?
    var loadTask: Task<Void, Never>?
    var dayTask: Task<Void, Never>?
    var request = UUID()
    var dayRequest = UUID()
    var fitted = false
    var loadError = false
    let dayTimelineView = FootprintDayTimelineView()
    let segmentCard = FootprintSegmentCard()
    let dayAccessory = UIStackView()
    var selectedSegment: Int?
    var dayRuns: [DayTrackStyle.Run] = []
    let playButton = UIButton.capsule(.tint)
    let speedButton = UIButton.capsule(.neutral)
    let replayHead = FootprintReplayHead()
    var replay: TrailPlayback?
    var replayTask: Task<Void, Never>?
    var replayRecenterAfter = Date.distantPast
    var replayLine: FootprintReplayLine?
    var replayDrawnAt = Date.distantPast
    var fittedDay: String?

    init(scope: Scope = .overview, range: FootprintRange = .all, data: FootprintBrowserData = FootprintBrowserData()) {
        let panel = FootprintBrowserPanelController(scope: scope)
        self.panel = panel
        panelNavigationController = NavigationController(rootViewController: panel)
        self.data = data
        self.range = range
        fitsRangeOnLoad = range != .all
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Footprint Map")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        view.accessibilityIdentifier = "footprint-browser"
        mapView.delegate = self
        mapView.pointOfInterestFilter = .excludingAll
        mapView.mapType = .mutedStandard
        mapView.showsUserLocation = false
        mapView.insetsLayoutMarginsFromSafeArea = false
        mapView.layoutMargins = .zero
        mapView.register(FootprintMarkerView.self, forAnnotationViewWithReuseIdentifier: "footprint-city")
        mapView.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier)
        mapView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(mapView)
        NSLayoutConstraint.activate([
            mapView.topAnchor.constraint(equalTo: view.topAnchor), mapView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: view.trailingAnchor), mapView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        setUpBaseMap()
        configurePanel(panel)
        panelNavigationController.modalPresentationStyle = .pageSheet
        panelNavigationController.isModalInPresentation = true
        panelNavigationController.delegate = self
        navigationItem.backAction = UIAction { [weak self] _ in self?.close() }
        setUpControls()
        render()
        if !recognition.isRunning { recognition.ensureStarted(store: recorder.store) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if presentedViewController == nil, !closing { presentPanel(animated: animated) }
        if !hasAppeared {
            scrollToSelectedRange(animated: false)
            WorkoutRouteImporter.shared.sync()
        }
        hasAppeared = true
        setNeedsUpdateProperties()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateCoveredHeight()
    }

    override func updateProperties() {
        super.updateProperties()
        guard viewIfLoaded?.window != nil else { return }
        applyBaseMap()
        let signature = "\(recorder.revision)|\(recognition.revision)"
        updateStatus()
        guard signature != loadedRevision else { return }
        loadedRevision = signature
        loadTask?.cancel()
        request = UUID()
        let token = request, store = recorder.store
        let spans = recorder.tripSpans().map { FootprintTripSpan(id: "\($0.ledgerId)", name: $0.name, interval: $0.interval) }
        loadTask = Task { [weak self] in
            do {
                let (result, trips) = try await Task.detached(priority: .userInitiated) {
                    let trips = FootprintTrip.collect(spans, now: .now) { (try? store.hasPoints(in: [$0])) ?? false }
                    return (try FootprintBrowserData.load(store), trips)
                }.value
                guard let self, request == token, !Task.isCancelled else { return }
                data = result
                self.trips = trips
                range = range.refreshed(with: trips)
                loadError = false
                render()
                if !fitted { fitMap(animated: false); fitted = !data.visits.isEmpty }
            } catch {
                guard let self, request == token else { return }
                loadError = true
                updateStatus()
            }
        }
    }

    private func setUpControls() {
        setUpRangeBar()
        rangeButton.configuration = .rangeChip(selected: false)
        rangeButton.showsMenuAsPrimaryAction = true
        rangeButton.accessibilityIdentifier = "footprint-browser-range"
        fitButton.configuration?.image = MusubiIcon.glyph(for: "arrow.up.left.and.arrow.down.right", side: 20)
        fitButton.configuration?.baseForegroundColor = .iconInk
        fitButton.accessibilityLabel = String(localized: "Show all selected places")
        fitButton.accessibilityIdentifier = "footprint-browser-fit"
        fitButton.addAction(UIAction { [weak self] _ in self?.fitMap(animated: true) }, for: .primaryActionTriggered)
        for control in [rangeButton, fitButton] {
            control.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(control)
        }
        fitButtonBottom = fitButton.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16)
        NSLayoutConstraint.activate([
            rangeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            rangeButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            fitButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20), fitButtonBottom,
            fitButton.widthAnchor.constraint(equalToConstant: 44), fitButton.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    func render() {
        updateRange()
        if loadError { updateStatus(); return }
        switch scope {
        case .overview: renderOverview()
        case .city: renderCity()
        case .day: loadDayIfNeeded()
        }
        renderRangeTrack()
        renderHighlights()
    }

    func updateRange() {
        if case .day(let id, let date, let zone) = scope {
            rangeBar.isHidden = true
            rangeButton.isHidden = false
            panel.title = dateTitle(date, zone: TimeZone(identifier: zone) ?? .gmt)
            rangeButton.configuration?.title = dateTitle(date, zone: TimeZone(identifier: zone) ?? .gmt)
            let dates = data.days(cityID: id, range: rangeInterval), index = dates.firstIndex(of: date) ?? 0
            rangeButton.menu = UIMenu(children: dates[max(0, index - 3)..<min(dates.count, index + 4)].map { day in
                UIAction(title: dateTitle(day, zone: TimeZone(identifier: zone) ?? .gmt), state: day == date ? .on : .off) { [weak self] _ in
                    self?.scope = .day(id, day, zone)
                    self?.dayPoints = []
                    self?.daySegments = []
                    self?.dayRequest = UUID()
                    self?.loadedDay = nil
                    self?.render()
                }
            })
            rangeButton.configuration?.image = MusubiIcon.uiImage(for: "calendar", side: 18)
            rangeButton.configuration?.imagePadding = 8
        } else {
            rangeBar.isHidden = false
            rangeButton.isHidden = true
            panel.title = selectedCity.map(displayName) ?? String(localized: "Visited Places")
            updateRangeBar()
        }
    }

    var selectedCity: LifetimeCity? { scope.cityID.flatMap(data.place) }
    var loadedDay: String? {
        get { dayCacheKey }
        set { dayCacheKey = newValue }
    }
    private var dayCacheKey: String?

    func displayName(_ city: LifetimeCity) -> String {
        FootprintPlaceNames.shared.name(countryCode: city.countryCode, city: city.city, at: city.center)
    }

    func dateTitle(_ date: String, zone: TimeZone) -> String {
        guard let at = LocalClock.instant(date, "12:00", zone.identifier) else { return date }
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.setLocalizedDateFormatFromTemplate("yMMMd")
        return formatter.string(from: at)
    }
}
