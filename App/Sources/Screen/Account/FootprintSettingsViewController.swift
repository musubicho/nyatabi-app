import CoreLocation
import CoreMotion
import LedgerDomain
import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class FootprintSettingsViewController: UIViewController, UICollectionViewDelegate, UIDocumentPickerDelegate {
    enum Section: Hashable { case hero, pro, lifetime, recording, saving, data, access, clear }
    enum Mode: Hashable { case trips, everyday }
    enum Item: Hashable { case pro, map, insights, mode(Mode), autoFine, workouts, places, pause, export, importFile, analyze, storage, location, motion, clear }

    private struct Content {
        var isPro = false
        var settings = FootprintSettings()
        var places: [FrequentPlace] = []
        var authorization = CLAuthorizationStatus.notDetermined
        var motion = CMMotionActivityManager.authorizationStatus()
        var importing: FootprintImporter.Phase?
    }

    private let recorder = FootprintRecorder.shared
    private let importer = FootprintImporter.shared
    var showsImport = false
    private var content = Content()
    private var summary: LifetimeSummary?
    private var gate = LifetimeReloadGate()
    private var lifetimeTask: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let pauseSwitch = UISwitch()
    private let autoFineSwitch = UISwitch()
    private let workoutsSwitch = UISwitch()
    private let motionManager = CMMotionActivityManager()

    init() {
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Footprint")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        pauseSwitch.accessibilityIdentifier = "footprint-pause"
        pauseSwitch.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            recorder.settings.pauseWhenStill = pauseSwitch.isOn
        }, for: .valueChanged)
        autoFineSwitch.accessibilityIdentifier = "footprint-auto-fine"
        autoFineSwitch.addAction(UIAction { [weak self] _ in self?.toggleAutoFine() }, for: .valueChanged)
        workoutsSwitch.accessibilityIdentifier = "footprint-workouts"
        workoutsSwitch.addAction(UIAction { [weak self] _ in self?.toggleWorkouts() }, for: .valueChanged)
        setUpCollectionView()
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setNeedsUpdateProperties() }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let selected = collectionView.indexPathsForSelectedItems ?? []
        guard !selected.isEmpty else { return }
        guard let coordinator = transitionCoordinator else {
            for path in selected { collectionView.deselectItem(at: path, animated: animated) }
            return
        }
        coordinator.animate { [weak self] _ in
            for path in selected { self?.collectionView.deselectItem(at: path, animated: animated) }
        } completion: { [weak self] context in
            guard context.isCancelled else { return }
            for path in selected { self?.collectionView.selectItem(at: path, animated: false, scrollPosition: []) }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setNeedsUpdateProperties()
    }

    override func updateProperties() {
        super.updateProperties()
        content = Content(isPro: BillingModel.shared.isPro, settings: recorder.settings, places: recorder.places, authorization: recorder.authorization,
                          importing: importer.phase)
        if showsImport || importer.failed, viewIfLoaded?.window != nil, presentedViewController == nil {
            showsImport = false
            FootprintImportPresenter.present(from: self)
        }
        reload()
        updateLifetime()
    }

    private func updateLifetime() {
        switch gate.decide(revision: recorder.revision + FootprintRecognition.shared.revision, range: 0, now: Date()) {
        case .load:
            retry?.cancel()
            lifetimeTask?.cancel()
            lifetimeTask = Task { [weak self, recorder] in
                let summary = await recorder.lifetime(budget: 600)
                guard let self, !Task.isCancelled else { return }
                self.summary = summary
                reload()
            }
        case .wait(let seconds):
            retry?.cancel()
            retry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                self?.setNeedsUpdateProperties()
            }
        case .none: break
        }
    }

    private func setUpCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [unowned self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            configuration.backgroundColor = .pageBackground
            let section = dataSource.sectionIdentifier(for: index)
            configuration.headerMode = section.flatMap(header) == nil ? .none : .supplementary
            configuration.footerMode = section.flatMap(footer) == nil ? .none : .supplementary
            if section == .hero { configuration.showsSeparators = false }
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .pageBackground
        collectionView.accessibilityIdentifier = "footprint-settings"
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let plain = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [unowned self] cell, _, item in configure(cell, item) }
        let hero = UICollectionView.CellRegistration<LifetimeCardCell, Item> { [unowned self] cell, _, _ in
            cell.backgroundConfiguration = card()
            cell.configurationUpdateHandler = Self.updateBackground
            cell.title.text = String(localized: "Your Footprint")
            cell.subtitle.text = summary.map {
                $0.segments.isEmpty && $0.cities.isEmpty
                    ? String(localized: "Import your history or start recording to see your places here.")
                    : FootprintFormat.totals($0)
            } ?? String(localized: "Loading…")
            cell.thumbnail.update(segments: summary?.segments ?? [], cities: summary?.cities.map(\.center) ?? [])
            cell.accessibilityLabel = [cell.title.text, cell.subtitle.text].compactMap(\.self).joined(separator: ", ")
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, item in
            switch item {
            case .map: view.dequeueConfiguredReusableCell(using: hero, for: indexPath, item: item)
            default: view.dequeueConfiguredReusableCell(using: plain, for: indexPath, item: item)
            }
        }
        let caption = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { _, _, _ in }
        let footerCaption = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { _, _, _ in }
        dataSource.supplementaryViewProvider = { [unowned self] view, kind, indexPath in
            let isHeader = kind == UICollectionView.elementKindSectionHeader
            let cell = view.dequeueConfiguredReusableSupplementary(using: isHeader ? caption : footerCaption, for: indexPath)
            var configuration: UIListContentConfiguration = isHeader ? .header() : .footer()
            let section = dataSource.sectionIdentifier(for: indexPath.section)
            configuration.text = section.flatMap(isHeader ? header : footer)
            cell.contentConfiguration = configuration
            return cell
        }
    }

    private func reload() {
        guard let dataSource else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.hero])
        snapshot.appendItems([.map], toSection: .hero)
        if !content.isPro { snapshot.appendSections([.pro]); snapshot.appendItems([.pro]) }
        snapshot.appendSections([.lifetime, .recording, .saving, .data, .access, .clear])
        snapshot.appendItems([.insights], toSection: .lifetime)
        snapshot.appendItems([.mode(.trips), .mode(.everyday), .autoFine, .workouts], toSection: .recording)
        snapshot.appendItems([.places, .pause], toSection: .saving)
        snapshot.appendItems([.export, .importFile, .analyze, .storage], toSection: .data)
        snapshot.appendItems([.location, .motion], toSection: .access)
        snapshot.appendItems([.clear], toSection: .clear)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().itemIdentifiers.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func header(_ section: Section) -> String? {
        switch section {
        case .recording: String(localized: "Recording")
        case .saving: String(localized: "Saving Battery")
        case .data: String(localized: "Your Data")
        case .access: String(localized: "Access")
        default: nil
        }
    }

    private func footer(_ section: Section) -> String? {
        switch section {
        case .recording: String(localized: "Battery Saver keeps the route between places and uses almost no battery. Fine draws the streets you walk and shows the location indicator. Low Power Mode always drops to Battery Saver. Apple Watch workout routes are read from Health and stay on this iPhone.")
        case .saving: String(localized: "Inside a frequent place, only arriving and leaving are saved. Pausing uses Motion & Fitness to notice when you start moving again.")
        case .clear: String(localized: "Tracks and places stay on this iPhone. Cities you checked in to stay in each trip.")
        default: nil
        }
    }

    private func recordingMenuButton(_ mode: Mode) -> UIButton {
        let pro = content.isPro
        let selected: TrackPrecision? = mode == .trips ? content.settings.shownTripDefault(pro: pro) : content.settings.shownEveryday(pro: pro)
        let choices: [TrackPrecision?] = mode == .trips ? [.saver, .fine] : [nil, .saver, .fine]
        var configuration = UIButton.Configuration.plain()
        configuration.title = selected?.title ?? String(localized: "Off")
        configuration.image = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(scale: .small))
        configuration.imagePlacement = .trailing
        configuration.imagePadding = Spacing.xs
        configuration.baseForegroundColor = .secondaryLabel
        configuration.contentInsets = .zero
        let button = UIButton(configuration: configuration)
        button.showsMenuAsPrimaryAction = true
        button.accessibilityIdentifier = mode == .trips ? "footprint-trips-menu" : "footprint-everyday-menu"
        button.accessibilityLabel = mode == .trips ? String(localized: "During Trips") : String(localized: "Everyday")
        button.accessibilityValue = configuration.title
        button.menu = UIMenu(options: .singleSelection, children: choices.map { precision in
            let pick = FootprintPlan.pick(precision, shown: selected, pro: pro)
            return UIAction(title: precision?.title ?? String(localized: "Off"), subtitle: pick == .upgrade ? Brand.pro : nil, state: selected == precision ? .on : .off) { [weak self] _ in
                guard let self else { return }
                switch pick {
                case .keep: return
                case .upgrade: return present(PaywallViewController(context: .settings(.pro)), animated: true)
                case .apply: break
                }
                if mode == .trips {
                    if let precision { recorder.settings.tripDefault = precision }
                } else { chooseEveryday(precision) }
                setNeedsUpdateProperties()
            }
        })
        return button
    }

    private func configure(_ cell: UICollectionViewListCell, _ item: Item) {
        cell.accessibilityIdentifier = nil
        cell.accessories = []
        cell.backgroundConfiguration = card()
        cell.configurationUpdateHandler = Self.updateBackground
        switch item {
        case .pro:
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(Brand.pro, subtitle: String(localized: "Trips record for free. Pro adds everyday places and Fine mode."), symbol: "sparkles", color: .accentColor, chevron: true)
            }
        case .mode(let mode):
            cell.contentConfiguration = UIHostingConfiguration {
                mode == .trips
                    ? TileRow(String(localized: "During Trips"), subtitle: String(localized: "Starts and stops with trip dates"), symbol: "calendar", color: .accentColor)
                    : TileRow(String(localized: "Everyday"), subtitle: String(localized: "All other days"), symbol: "house", color: .kin)
            }
            cell.accessories = [.customView(configuration: .init(customView: recordingMenuButton(mode), placement: .trailing()))]
        case .map:
            break
        case .autoFine, .workouts:
            configureToggle(cell, item)
        case .places:
            let summary = FootprintFormat.places(content.places)
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Frequent Places"), subtitle: summary, symbol: "mappin", color: .accentColor, chevron: true)
            }
        case .pause:
            pauseSwitch.isOn = content.settings.pauseWhenStill
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Pause When Still"), subtitle: String(localized: "While you sleep or sit for a while"), symbol: "battery.75percent", color: .secondary)
            }
            cell.accessories = [.customView(configuration: .init(customView: pauseSwitch, placement: .trailing()))]
        case .location:
            let value = content.authorization.title
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Location"), symbol: "location", color: .secondary, chevron: true) { Text(value) }
            }
        case .motion:
            let value = FootprintFormat.motion(content.motion)
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Motion & Fitness"), symbol: "figure.walk", color: .secondary, chevron: true) { Text(value) }
            }
        case .clear:
            var configuration = UIListContentConfiguration.cell()
            configuration.text = String(localized: "Clear All Footprints")
            configuration.textProperties.color = .systemRed
            cell.contentConfiguration = configuration
        case .insights:
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Insights"), subtitle: String(localized: "Distance, cities and days, year by year"), symbol: "chart.pie", color: .accentColor, chevron: true)
            }
        case .export:
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Export Footprints"), subtitle: String(localized: "GPX, CSV, GeoJSON or KML"), symbol: "square.and.arrow.up", color: .accentColor, chevron: true)
            }
        case .importFile:
            let phase = content.importing, fraction = importer.fraction
            cell.contentConfiguration = UIHostingConfiguration {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    TileRow(String(localized: "Import"), subtitle: FootprintFormat.importing(phase), symbol: "square.and.arrow.down", color: .kin, chevron: phase != nil)
                    if phase != nil { ProgressView(value: fraction).tint(Color.accentColor).padding(.leading, 32 + Spacing.m) }
                }
            }
            cell.accessibilityIdentifier = "footprint-import"
        case .analyze:
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Daily & Trip Days"), subtitle: FootprintSorting.shared.outdatedRules
                            ? String(localized: "Updated rules are ready to review")
                            : String(localized: "Trips, everyday days and your homes"),
                        symbol: "calendar.day.timeline.left", color: .accentColor, chevron: true)
            }
            cell.accessibilityIdentifier = "footprint-days"
        case .storage:
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Storage & Privacy"), subtitle: String(localized: "Space used, old tracks and privacy zones"), symbol: "internaldrive",
                        color: .secondary, chevron: true)
            }
        }
    }

    private func card() -> UIBackgroundConfiguration {
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .cardBackground
        return background
    }

    private static func updateBackground(_ cell: UICollectionViewCell, _ state: UICellConfigurationState) {
        var background = UIBackgroundConfiguration.listGroupedCell().updated(for: state)
        if !state.isSelected && !state.isHighlighted { background.backgroundColor = .cardBackground }
        cell.backgroundConfiguration = background
    }

    private func configureToggle(_ cell: UICollectionViewListCell, _ item: Item) {
        let auto = item == .autoFine
        let toggle = auto ? autoFineSwitch : workoutsSwitch
        toggle.isOn = content.isPro && (auto ? content.settings.autoFine : content.settings.readWorkouts)
        cell.contentConfiguration = UIHostingConfiguration {
            auto
                ? TileRow(String(localized: "Fine When Moving"), subtitle: String(localized: "Everyday walks and rides switch to Fine"), symbol: "record.circle", color: .accentColor)
                : TileRow(String(localized: "Apple Watch Workouts"), subtitle: String(localized: "Outdoor walks, runs, hikes and rides"), symbol: "figure.walk", color: .accentColor)
        }
        cell.accessories = [.customView(configuration: .init(customView: toggle, placement: .trailing()))]
    }

    private func toggleAutoFine() {
        guard content.isPro else {
            autoFineSwitch.setOn(false, animated: true)
            return present(PaywallViewController(context: .settings(.pro)), animated: true)
        }
        recorder.settings.autoFine = autoFineSwitch.isOn
        if autoFineSwitch.isOn, CMMotionActivityManager.authorizationStatus() == .notDetermined { requestMotion() }
    }

    private func toggleWorkouts() {
        guard content.isPro else {
            workoutsSwitch.setOn(false, animated: true)
            return present(PaywallViewController(context: .settings(.pro)), animated: true)
        }
        let enabled = workoutsSwitch.isOn
        Task { [weak self] in
            await WorkoutRouteImporter.shared.setEnabled(enabled)
            self?.setNeedsUpdateProperties()
        }
    }

    private func chooseEveryday(_ precision: TrackPrecision?) {
        let turningOn = recorder.settings.everyday == nil && precision != nil
        recorder.settings.everyday = precision
        if turningOn, recorder.authorization != .authorizedAlways { FootprintIntro.present(for: nil, from: self) }
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .pro, .map, .insights, .places, .export, .analyze, .storage, .location, .motion, .clear: true
        case .importFile: true
        default: false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        defer {
            if navigationController?.topViewController === self || navigationController == nil {
                collectionView.deselectItem(at: indexPath, animated: true)
            }
        }
        switch dataSource.itemIdentifier(for: indexPath) {
        case .pro: present(PaywallViewController(context: .settings(.pro)), animated: true)
        case .map: navigationController?.pushViewController(FootprintBrowserViewController(), animated: true)
        case .places: navigationController?.pushViewController(FrequentPlacesViewController(), animated: true)
        case .insights: navigationController?.pushViewController(FootprintInsightsViewController(), animated: true)
        case .export: present(UIHostingController(rootView: FootprintExportSheet()), animated: true)
        case .importFile: importer.isRunning ? FootprintImportPresenter.present(from: self) : pickImport()
        case .analyze: navigationController?.pushViewController(FootprintReviewViewController(), animated: true)
        case .storage: navigationController?.pushViewController(FootprintDataViewController(), animated: true)
        case .location: recorder.requestPermission()
        case .motion: requestMotion()
        case .clear: confirmClear()
        default: break
        }
    }

    private func requestMotion() {
        guard CMMotionActivityManager.authorizationStatus() == .notDetermined else {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            return
        }
        motionManager.queryActivityStarting(from: Date().addingTimeInterval(-60), to: Date(), to: .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.setNeedsUpdateProperties() }
        }
    }

    private func pickImport() {
        let types = [UTType.json, UTType(filenameExtension: "gpx"), UTType(filenameExtension: "geojson")].compactMap(\.self)
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        importer.start(url)
        showsImport = true
        setNeedsUpdateProperties()
    }

    private func confirmClear() {
        let alert = UIAlertController(title: String(localized: "Clear all footprints on this iPhone?"),
                                      message: String(localized: "Tracks, frequent places and your lifetime cities are removed. Cities you checked in to stay in each trip."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Clear All Footprints"), style: .destructive) { [weak self] _ in self?.recorder.clearAll() })
        present(alert, animated: true)
    }
}
