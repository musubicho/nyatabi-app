import LedgerDomain
import LedgerPersistence
import MapKit
import SwiftUI
import UIKit

@MainActor enum JourneyMapController {
    static func make(model: JourneyMapModel, date: String? = nil, placeId: EntityID? = nil, expenseId: EntityID? = nil, companions: Bool = false,
                     focus: Set<EntityID> = [], onReveal: @escaping (String, EntityID?) -> Void) -> UIViewController {
        JourneyMapViewController(model: model, date: date, placeId: placeId, expenseId: expenseId, companions: companions, focus: focus, onReveal: onReveal)
    }
}

final class JourneyMapViewController: UIViewController {
    private let model: JourneyMapModel
    private let initialDate: String?
    private let initialPlaceId: EntityID?
    private let initialExpenseId: EntityID?
    private let onReveal: (String, EntityID?) -> Void
    private lazy var map = JourneyMapView(model: model, interactive: true)
    fileprivate lazy var panel = JourneyMapPanelController(model: model)
    fileprivate var panelIsBeside = false
    private let dateScroll = UIScrollView()
    private let dateStack = UIStackView()
    private let fitButton = UIButton(configuration: .glass())
    private var date: String?
    private var selection: JourneyMapSelection?
    private var selectedEvent: JourneyMapDay.Event?
    private var movedEvent: JourneyMapDay.Event?
    private var alternatives: [JourneyMapSelection] = []
    private var notice: String?
    private var showsIdeas = false
    private var showsExpenses = false
    private var showsTrack = true
    private var showsCompanions = true
    private var companionsMode = false
    private let focus: Set<EntityID>
    private var started = false
    private var closing = false
    private var pendingFit: [Place]?
    private var collapsedHeight: CGFloat = 96
    private var coveredHeight: CGFloat = 0
    private var shownDays: [String] = []
    private var shownEvents: [String] = []
    private static let collapsed = UISheetPresentationController.Detent.Identifier("collapsed")
    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    init(model: JourneyMapModel, date: String?, placeId: EntityID?, expenseId: EntityID?, companions: Bool = false, focus: Set<EntityID> = [],
         onReveal: @escaping (String, EntityID?) -> Void) {
        companionsMode = companions
        self.focus = focus
        self.model = model
        initialDate = date
        initialPlaceId = placeId
        initialExpenseId = expenseId
        self.onReveal = onReveal
        super.init(nibName: nil, bundle: nil)
        title = model.ledger.name
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.backAction = UIAction { [weak self] _ in self?.close(revealing: nil, planId: nil) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        map.translatesAutoresizingMaskIntoConstraints = false
        map.onPick = { [weak self] in self?.pick($0) }
        map.onCompanionAction = { [weak self] in self?.companionAction($0, $1) }
        view.addSubview(map)

        dateScroll.showsHorizontalScrollIndicator = false
        dateScroll.translatesAutoresizingMaskIntoConstraints = false
        dateStack.axis = .horizontal
        dateStack.spacing = Spacing.s
        dateStack.translatesAutoresizingMaskIntoConstraints = false
        dateScroll.addSubview(dateStack)
        view.addSubview(dateScroll)

        fitButton.configuration?.image = MusubiIcon.glyph(for: "arrow.up.left.and.arrow.down.right", side: 17)
        fitButton.configuration?.cornerStyle = .capsule
        fitButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)
        fitButton.accessibilityLabel = String(localized: "Show All Day Places")
        fitButton.accessibilityIdentifier = "journey-map-fit"
        fitButton.translatesAutoresizingMaskIntoConstraints = false
        let chip = UIHostingController(rootView: CompanionLiveChip(ledgerId: model.ledger.id))
        chip.sizingOptions = .intrinsicContentSize
        chip.view.backgroundColor = .clear
        chip.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(chip)
        view.addSubview(chip.view)
        chip.didMove(toParent: self)
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(updateLive), name: name, object: nil)
        }
        fitButton.addAction(UIAction { [weak self] _ in self?.fitDay(animated: true) }, for: .primaryActionTriggered)
        view.addSubview(fitButton)

        NSLayoutConstraint.activate([
            map.topAnchor.constraint(equalTo: view.topAnchor),
            map.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            map.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            map.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            dateScroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            dateScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dateScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dateScroll.heightAnchor.constraint(equalTo: dateStack.heightAnchor, constant: Spacing.l),
            dateStack.topAnchor.constraint(equalTo: dateScroll.contentLayoutGuide.topAnchor, constant: Spacing.s),
            dateStack.leadingAnchor.constraint(equalTo: dateScroll.contentLayoutGuide.leadingAnchor, constant: Spacing.l),
            dateStack.trailingAnchor.constraint(equalTo: dateScroll.contentLayoutGuide.trailingAnchor, constant: -Spacing.l),
            dateStack.bottomAnchor.constraint(equalTo: dateScroll.contentLayoutGuide.bottomAnchor, constant: -Spacing.s),
            chip.view.topAnchor.constraint(equalTo: dateScroll.bottomAnchor),
            chip.view.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            fitButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Spacing.l),
            fitButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Spacing.m),
        ])
        configureLayers()
        configurePanel()
        start()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        navigationController?.interactivePopGestureRecognizer?.isEnabled = false
        if presentedViewController == nil, !closing { presentPanel(animated: animated) }
        if let date { model.acquire(date) }
        updateLive()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.interactivePopGestureRecognizer?.isEnabled = true
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if let date { model.release(date) }
        updateLive()
    }

    @objc private func updateLive() {
        let onScreen = viewIfLoaded?.window != nil && UIApplication.shared.applicationState != .background
        let inTrip = if case .inProgress = TripStage(ledger: model.ledger, now: Date()) { true } else { false }
        let companions = CompanionLocations.shared
        let shown = (showsCompanions || companionsMode) && !companions.companions(in: model.ledger.id).isEmpty
        companions.setLive(onScreen && inTrip && shown, ledgerId: model.ledger.id)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        map.chromeInsets = UIEdgeInsets(top: dateScroll.frame.maxY + Spacing.m, left: Spacing.xl,
                                        bottom: coveredHeight + Spacing.xl, right: Spacing.xl)
        if let places = pendingFit, map.bounds.width > 0 {
            pendingFit = nil
            let companions = CompanionLocations.coordinates(of: CompanionLocations.shared.companions(in: model.ledger.id), focus: focus)
            if companionsMode, !companions.isEmpty { return map.fit(coordinates: companions, animated: false) }
            if places.isEmpty, map.trackCoordinates.isEmpty { showDestination() } else { map.fit(places, animated: false) }
        }
    }

    override func updateProperties() {
        super.updateProperties()
        let days = model.days.map(\.date)
        let events = model.days.flatMap(\.events).map(\.id)
        if days != shownDays { shownDays = days; rebuildDateBar() }
        guard events != shownEvents else { return }
        shownEvents = events
        if case .event(let id) = selection, !events.contains(id) {
            movedEvent = selectedEvent.flatMap { old in
                model.days.flatMap(\.events).first { $0.plan.id == old.plan.id && $0.role == old.role && $0.date != old.date }
            }
            selection = nil; selectedEvent = nil; alternatives = []
            notice = movedEvent == nil ? String(localized: "This plan changed. Choose it again from the list.") : nil
            sync()
        }
        if let date, model.day(date) == nil { setDate(model.initialDate()) }
    }

    private func start() {
        let defaults = UserDefaults.standard
        showsIdeas = defaults.bool(forKey: model.preferencePrefix + ".ideas")
        showsExpenses = defaults.bool(forKey: model.preferencePrefix + ".expenses")
        showsTrack = defaults.object(forKey: model.preferencePrefix + ".track") as? Bool ?? true
        map.showsTrack = showsTrack
        showsCompanions = defaults.object(forKey: model.preferencePrefix + ".companions") as? Bool ?? true
        map.showsCompanions = showsCompanions || companionsMode
        var initial = model.initialDate(explicit: initialDate)
        if let placeId = initialPlaceId,
           let row = model.expenses.first(where: { row in initialExpenseId.map { $0 == row.id } ?? (row.placeId == placeId) }) {
            initial = model.expenseDate(row)
            showsExpenses = true
            selection = .expense(row.id)
        }
        date = initial
        model.remember(initial)
        map.date = initial
        if let placeId = initialPlaceId, let place = model.places[placeId] { pendingFit = [place] }
        else { pendingFit = model.markers(date: initial).map(\.place) }
        rebuildDateBar()
        sync()
    }

    private func configureLayers() {
        let menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else { return completion([]) }
            var items: [UIMenuElement] = [
                UIAction(title: String(localized: "Want to Go"), state: showsIdeas ? .on : .off) { [weak self] _ in self?.toggleIdeas() },
                UIAction(title: String(localized: "Expenses"), state: showsExpenses ? .on : .off) { [weak self] _ in self?.toggleExpenses() },
                UIAction(title: String(localized: "Track"), state: showsTrack ? .on : .off) { [weak self] _ in self?.toggleTrack() },
                UIAction(title: String(localized: "Companions"), state: showsCompanions ? .on : .off) { [weak self] _ in self?.toggleCompanions() },
            ]
            let ledger = model.ledger
            if let window = FootprintRecorder.shared.windows.first(where: { $0.ledgerId == ledger.id }) {
                let fine = window.precision == .fine
                let action = UIAction(title: String(localized: "Fine Track Today"), subtitle: String(localized: "Only changes today. Uses more battery."),
                                      state: fine ? .on : .off) { [weak self] _ in
                    guard BillingModel.shared.isPro else {
                        self?.present(PaywallViewController(context: .settings(.pro)), animated: true)
                        return
                    }
                    FootprintRecorder.shared.setToday(fine ? .saver : .fine, for: ledger)
                }
                items.append(UIMenu(options: .displayInline, children: [action]))
            }
            if let date {
                items.append(UIAction(title: String(localized: "Refresh Estimates"), musubi: "arrow.clockwise") { [weak self] _ in
                    self?.model.refresh(date)
                })
            }
            completion(items)
        }])
        let item = UIBarButtonItem(title: String(localized: "Map Layers"), image: MusubiIcon.glyph(for: "square.3.layers.3d", side: 18), menu: menu)
        item.accessibilityIdentifier = "journey-map-layers"
        var buttons = [item]
        if !DeveloperMode.isSandbox, (try? model.store.isOwner(ledgerId: model.ledger.id)) == true {
            let share = UIBarButtonItem(image: MusubiIcon.glyph(for: "square.and.arrow.up", side: 18), primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                (presentedViewController ?? self).present(UINavigationController(rootViewController: JourneyShareManageController(ledger: model.ledger, date: date)), animated: true)
            })
            share.accessibilityLabel = String(localized: "Share Itinerary")
            share.accessibilityIdentifier = "journey-map-share"
            buttons.insert(share, at: 0)
        }
        navigationItem.rightBarButtonItems = buttons
    }

    private func toggleIdeas() {
        showsIdeas.toggle()
        UserDefaults.standard.set(showsIdeas, forKey: model.preferencePrefix + ".ideas")
        sync()
    }

    private func toggleCompanions() {
        showsCompanions.toggle()
        if !showsCompanions { companionsMode = false }
        UserDefaults.standard.set(showsCompanions, forKey: model.preferencePrefix + ".companions")
        updateLive()
        sync()
    }

    private func companionAction(_ deviceId: EntityID, _ action: CompanionAction) {
        let ledgerId = model.ledger.id
        switch action {
        case .locate:
            CompanionLocations.shared.locate(ledgerId: ledgerId, deviceId: deviceId)
        case .directions:
            guard let companion = CompanionLocations.shared.companions(in: ledgerId).first(where: { $0.id == deviceId }), let fix = companion.fix else { return }
            let item = MKMapItem(location: CLLocation(latitude: fix.latitude, longitude: fix.longitude), address: nil)
            item.name = companion.name
            item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
        }
    }

    private func toggleTrack() {
        showsTrack.toggle()
        UserDefaults.standard.set(showsTrack, forKey: model.preferencePrefix + ".track")
        sync()
    }

    private func toggleExpenses() {
        showsExpenses.toggle()
        UserDefaults.standard.set(showsExpenses, forKey: model.preferencePrefix + ".expenses")
        sync()
    }

    private func configurePanel() {
        panel.onSelect = { [weak self] in self?.select($0) }
        panel.onDate = { [weak self] in self?.changeDate($0) }
        panel.onCompanionAction = { [weak self] in self?.companionAction($0, $1) }
        panel.onEdit = { [weak self] plan in
            guard let self else { return }
            PlanForm.present(from: presentedViewController ?? self, ledger: model.ledger, plan: plan, date: nil)
        }
        panel.onExpense = { [weak self] row in
            self?.presentPanelExpense(row.id)
        }
        panel.onReveal = { [weak self] plan in
            guard let self, let date else { return }
            close(revealing: date, planId: plan?.id)
        }
        panel.onClose = { [weak self] in self?.close(revealing: nil, planId: nil) }
        panel.onHeaderHeight = { [weak self] height in
            guard let self else { return }
            collapsedHeight = height.rounded(.up)
            panel.sheetPresentationController?.invalidateDetents()
        }
        panel.onLayout = { [weak self] in self?.updateCoveredHeight() }
        panel.isModalInPresentation = true
    }

    private func presentPanel(animated: Bool) {
        if let sheet = panel.sheetPresentationController {
            sheet.detents = [.custom(identifier: Self.collapsed) { [weak self] _ in self?.collapsedHeight ?? 96 }, .medium(), .large()]
            sheet.largestUndimmedDetentIdentifier = .medium
            sheet.prefersGrabberVisible = true
            let accessible = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            sheet.selectedDetentIdentifier = accessible ? .large : selection == nil ? Self.collapsed : .medium
            sheet.delegate = self
            panelIsBeside = panelBeside(for: view.bounds.size)
            sheet.placeBeside(panelIsBeside, in: view)
            updatePanelBackground()
        }
        present(panel, animated: animated)
    }


    private func updateCoveredHeight() {
        guard panel.view.window != nil else { return }
        let frame = panel.view.convert(panel.view.bounds, to: view)
        let beside = panelIsBeside
        additionalSafeAreaInsets.left = beside ? max(0, frame.maxX - view.safeAreaInsets.left + additionalSafeAreaInsets.left) : 0
        let covered = beside ? 0 : min(max(0, view.bounds.height - frame.minY), view.bounds.height * 0.55)
        guard abs(covered - coveredHeight) > 0.5 else { return }
        coveredHeight = covered
        let system = view.safeAreaInsets.bottom - additionalSafeAreaInsets.bottom
        additionalSafeAreaInsets.bottom = max(0, covered - system)
        view.setNeedsLayout()
    }

    private func setDetent(_ identifier: UISheetPresentationController.Detent.Identifier) {
        guard let sheet = panel.sheetPresentationController, sheet.selectedDetentIdentifier != identifier else { return }
        sheet.animateChanges { sheet.selectedDetentIdentifier = identifier }
        updatePanelBackground()
    }

    private func updatePanelBackground() {
        let full = panel.sheetPresentationController?.selectedDetentIdentifier == .large
        panel.view.backgroundColor = full ? .pageBackground : .clear
        panel.glass = !full
    }

    private func close(revealing date: String?, planId: EntityID?) {
        closing = true
        let finish = { [weak self] in
            self?.navigationController?.popViewController(animated: true)
            if let date { self?.onReveal(date, planId) }
        }
        if presentedViewController != nil { dismiss(animated: true, completion: finish) } else { finish() }
    }

    private func changeDate(_ value: String?) {
        selection = nil; selectedEvent = nil; alternatives = []
        setDate(value)
    }

    private func setDate(_ value: String?) {
        companionsMode = false
        guard value != date else { sync(); return }
        if let date { model.release(date) }
        if let value { model.acquire(value) }
        date = value
        model.remember(value)
        notice = nil; movedEvent = nil
        map.date = value
        rebuildDateBar()
        revealSelectedDate(animated: true)
        sync()
        if let selection { focus(selection) } else { fitDay(animated: !reduceMotion) }
    }

    private func fitDay(animated: Bool) {
        fit(model.markers(date: date).map(\.place), animated: animated)
    }

    private func showDestination() {
        let zone = model.ledger.timeZone ?? TimeZone.current.identifier
        let day = date.flatMap { LocalClock.instant($0, "12:00", zone) } ?? Date()
        Task { [weak self, model] in
            guard let region = await PlaceSearch.destinationRegion(ledgerId: model.ledger.id, date: day) else { return }
            self?.map.mapView.setRegion(region, animated: false)
        }
    }

    private func fit(_ places: [Place], animated: Bool) {
        guard !places.isEmpty || !map.trackCoordinates.isEmpty else { return showDestination() }
        let covered: CGFloat = switch panel.sheetPresentationController?.selectedDetentIdentifier {
        case Self.collapsed?: collapsedHeight + Spacing.s
        case UISheetPresentationController.Detent.Identifier.medium?: view.bounds.height * 0.5
        default: coveredHeight
        }
        map.chromeInsets.bottom = min(covered, view.bounds.height * 0.55) + Spacing.xl
        map.fit(places, animated: animated)
    }

    private func pick(_ choices: [JourneyMapSelection]) {
        alternatives = choices.count > 1 ? choices : []
        if choices.isEmpty { selection = nil; selectedEvent = nil; sync(); return }
        if choices.count > 1 {
            selection = nil
            setDetent(.medium)
            sync()
            fit(map.markers.filter { marker in marker.selections.contains { choices.contains($0) } }.map(\.place), animated: !reduceMotion)
        }
        else if let first = choices.first { select(first) }
    }

    private func select(_ value: JourneyMapSelection) {
        selection = value; notice = nil; movedEvent = nil
        if case .event(let id) = value {
            selectedEvent = model.days.flatMap(\.events).first { $0.id == id }
            if let selectedEvent, date != selectedEvent.date { setDate(selectedEvent.date) }
        } else { selectedEvent = nil }
        if panel.sheetPresentationController?.selectedDetentIdentifier == Self.collapsed { setDetent(.medium) }
        sync()
        focus(value)
    }

    private func focus(_ value: JourneyMapSelection) {
        let place: Place? = switch value {
        case .event(let id): model.days.flatMap(\.events).first { $0.id == id }?.place
        case .idea(let id): model.ideas.first { $0.id == id }?.placeId.flatMap { model.places[$0] }
        case .expense(let id): model.expenses.first { $0.id == id }?.placeId.flatMap { model.places[$0] }
        }
        if let place { fit([place], animated: !reduceMotion) }
    }

    private func sync() {
        map.selection = selection
        map.showsIdeas = showsIdeas
        map.showsExpenses = showsExpenses
        map.showsTrack = showsTrack
        map.showsCompanions = showsCompanions || companionsMode
        panel.state = .init(date: date, selection: selection, alternatives: alternatives, showsIdeas: showsIdeas,
                            showsExpenses: showsExpenses, notice: notice, movedEvent: movedEvent, showsCompanions: companionsMode)
    }
}

extension JourneyMapViewController {
    private func rebuildDateBar() {
        dateStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        dateStack.addArrangedSubview(dateButton(nil, title: String(localized: "Overview"), detail: String(localized: "\(model.days.count) days")))
        for day in model.days {
            let short = LocalClock.day(day.date).flatMap(Calendar.current.date(from:))?
                .formatted(.dateTime.month(.defaultDigits).day().weekday(.abbreviated)) ?? day.date
            if let index = model.tripDay(day.date) { dateStack.addArrangedSubview(dateButton(day.date, title: TripDayText.day(index), detail: short)) }
            else { dateStack.addArrangedSubview(dateButton(day.date, title: short, detail: nil)) }
        }
        view.layoutIfNeeded()
        revealSelectedDate(animated: false)
    }

    private func dateButton(_ value: String?, title: String, detail: String?) -> UIButton {
        let selected = value == date
        var configuration: UIButton.Configuration = selected ? .prominentGlass() : .glass()
        configuration.title = title
        configuration.subtitle = detail
        configuration.titleAlignment = .leading
        configuration.titlePadding = 0
        configuration.baseForegroundColor = selected ? .white : .label
        configuration.contentInsets = NSDirectionalEdgeInsets(top: Spacing.s, leading: 14, bottom: Spacing.s, trailing: 14)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .subheadline).appScaledFont(for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 22)
            return attributes
        }
        configuration.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFontMetrics(forTextStyle: .caption2).appScaledFont(for: .systemFont(ofSize: 11), maximumPointSize: 17)
            attributes.foregroundColor = selected ? UIColor.white.withAlphaComponent(0.85) : .secondaryLabel
            return attributes
        }
        let button = UIButton(configuration: configuration)
        if selected { button.tintColor = .accent }
        button.accessibilityTraits = selected ? [.button, .selected] : .button
        button.accessibilityIdentifier = "journey-map-date-\(value ?? "overview")"
        button.addAction(UIAction { [weak self] _ in self?.changeDate(value) }, for: .primaryActionTriggered)
        return button
    }

    private func revealSelectedDate(animated: Bool) {
        let id = "journey-map-date-\(date ?? "overview")"
        guard let button = dateStack.arrangedSubviews.first(where: { $0.accessibilityIdentifier == id }) else { return }
        let frame = button.convert(button.bounds, to: dateScroll)
        let x = min(max(0, frame.midX - dateScroll.bounds.width / 2), max(0, dateScroll.contentSize.width - dateScroll.bounds.width))
        dateScroll.setContentOffset(CGPoint(x: x, y: 0), animated: animated)
    }
}

extension JourneyMapViewController: UISheetPresentationControllerDelegate {
    func sheetPresentationControllerDidChangeSelectedDetentIdentifier(_ sheetPresentationController: UISheetPresentationController) {
        updatePanelBackground()
    }
}

extension JourneyMapViewController {
    fileprivate func presentPanelExpense(_ id: EntityID) {
        let detail = UINavigationController(rootViewController: ExpenseDetailViewController(expenseId: id, myParticipantId: nil))
        detail.sheetPresentationController?.placeBeside(panelBeside(for: view.bounds.size), in: view)
        (presentedViewController ?? self).present(detail, animated: true)
    }

    fileprivate func panelBeside(for size: CGSize) -> Bool {
        (navigationController as? NavigationController)?.spreads == true && SpreadArrangement.isAvailable && size.width > size.height
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        panelIsBeside = panelBeside(for: size)
        panel.sheetPresentationController?.placeBeside(panelIsBeside, in: view)
    }
}
