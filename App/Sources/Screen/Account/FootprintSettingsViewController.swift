import CoreLocation
import CoreMotion
import LedgerDomain
import SwiftUI
import UIKit

final class FootprintSettingsViewController: UIViewController, UICollectionViewDelegate {
    enum Section: Hashable { case pro, lifetime, recording, saving, access, clear }
    enum Mode: Hashable { case trips, everyday }
    enum Item: Hashable { case pro, lifetime, mode(Mode), choices(Mode), places, pause, location, motion, clear }

    private struct Content {
        var isPro = false
        var settings = FootprintSettings()
        var places: [FrequentPlace] = []
        var authorization = CLAuthorizationStatus.notDetermined
        var motion = CMMotionActivityManager.authorizationStatus()
    }

    private let recorder = FootprintRecorder.shared
    private var content = Content()
    private var summary = LifetimeSummary()
    private var gate = LifetimeReloadGate()
    private var loadToken = 0
    private var retry: Task<Void, Never>?
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let tripChips = ChoiceChips(titles: [TrackPrecision.saver.title, TrackPrecision.fine.title], identifier: "footprint-trips")
    private let everydayChips = ChoiceChips(titles: [String(localized: "Off"), TrackPrecision.saver.title, TrackPrecision.fine.title], identifier: "footprint-everyday")
    private let pauseSwitch = UISwitch()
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
        tripChips.onSelect = { [weak self] index in self?.recorder.settings.tripDefault = index == 0 ? .saver : .fine }
        everydayChips.onSelect = { [weak self] index in self?.chooseEveryday([nil, .saver, .fine][index]) }
        pauseSwitch.accessibilityIdentifier = "footprint-pause"
        pauseSwitch.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            recorder.settings.pauseWhenStill = pauseSwitch.isOn
        }, for: .valueChanged)
        setUpCollectionView()
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setNeedsUpdateProperties() }
        }
    }

    override func updateProperties() {
        super.updateProperties()
        content = Content(isPro: BillingModel.shared.isPro, settings: recorder.settings, places: recorder.places, authorization: recorder.authorization)
        switch gate.decide(revision: recorder.revision, range: 0, now: Date()) {
        case .load:
            loadToken += 1
            let token = loadToken
            Task { [weak self, recorder] in
                let summary = await recorder.lifetime(budget: 800)
                guard let self, loadToken == token else { return }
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
        case .none:
            break
        }
        reload()
    }

    private func setUpCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [unowned self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            configuration.backgroundColor = .pageBackground
            let section = dataSource.sectionIdentifier(for: index)
            configuration.headerMode = section.flatMap(header) == nil ? .none : .supplementary
            configuration.footerMode = section.flatMap(footer) == nil ? .none : .supplementary
            configuration.itemSeparatorHandler = { [unowned self] indexPath, separator in
                var separator = separator
                if case .mode = dataSource.itemIdentifier(for: indexPath) { separator.bottomSeparatorVisibility = .hidden }
                if case .choices = dataSource.itemIdentifier(for: indexPath) { separator.topSeparatorVisibility = .hidden }
                return separator
            }
            return NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .pageBackground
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
        let card = UICollectionView.CellRegistration<LifetimeCardCell, Item> { [unowned self] cell, _, _ in configure(cell) }
        let chips = UICollectionView.CellRegistration<HostedViewCell, Item> { [unowned self] cell, _, item in
            guard case .choices(let mode) = item else { return }
            configure(cell, mode)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, item in
            switch item {
            case .lifetime: view.dequeueConfiguredReusableCell(using: card, for: indexPath, item: item)
            case .choices: view.dequeueConfiguredReusableCell(using: chips, for: indexPath, item: item)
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
        if !content.isPro { snapshot.appendSections([.pro]); snapshot.appendItems([.pro]) }
        snapshot.appendSections([.lifetime, .recording, .saving, .access, .clear])
        snapshot.appendItems([.lifetime], toSection: .lifetime)
        snapshot.appendItems([.mode(.trips), .choices(.trips), .mode(.everyday), .choices(.everyday)], toSection: .recording)
        snapshot.appendItems([.places, .pause], toSection: .saving)
        snapshot.appendItems([.location, .motion], toSection: .access)
        snapshot.appendItems([.clear], toSection: .clear)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().itemIdentifiers.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func header(_ section: Section) -> String? {
        switch section {
        case .recording: String(localized: "Recording")
        case .saving: String(localized: "Saving Battery")
        case .access: String(localized: "Access")
        default: nil
        }
    }

    private func footer(_ section: Section) -> String? {
        switch section {
        case .recording: String(localized: "Battery Saver keeps the route between places and uses almost no battery. Fine draws the streets you walk and shows the location indicator. Low Power Mode always drops to Battery Saver.")
        case .saving: String(localized: "Inside a frequent place, only arriving and leaving are saved. Pausing uses Motion & Fitness to notice when you start moving again.")
        case .clear: String(localized: "Tracks and places stay on this iPhone. Cities you checked in to stay in each trip.")
        default: nil
        }
    }

    private func configure(_ cell: LifetimeCardCell) {
        cell.thumbnail.update(segments: summary.segments, cities: summary.cities.map(\.center))
        cell.title.text = String(localized: "Lifetime Footprint")
        cell.subtitle.text = summary.cities.isEmpty && summary.meters == 0 ? String(localized: "Nothing recorded yet") : FootprintFormat.totals(summary)
        cell.accessibilityLabel = cell.title.text
        cell.accessibilityValue = cell.subtitle.text
        cell.backgroundConfiguration = card()
    }

    private func configure(_ cell: HostedViewCell, _ mode: Mode) {
        let chips = mode == .trips ? tripChips : everydayChips
        let selected = mode == .trips ? (content.settings.tripDefault == .saver ? 0 : 1) : [nil, .saver, .fine].firstIndex(of: content.settings.everyday) ?? 0
        chips.update(selected: selected, enabled: content.isPro)
        cell.host(chips, .leading(inset: 32 + Spacing.m))
        cell.backgroundConfiguration = card()
    }

    private func configure(_ cell: UICollectionViewListCell, _ item: Item) {
        cell.accessories = []
        cell.backgroundConfiguration = card()
        let pro = content.isPro
        switch item {
        case .pro:
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(Brand.pro, subtitle: String(localized: "Footprint records your trips and everyday places with Pro."), symbol: "sparkles", color: .accentColor, chevron: true)
            }
        case .mode(let mode):
            cell.contentConfiguration = UIHostingConfiguration {
                mode == .trips
                    ? TileRow(String(localized: "During Trips"), subtitle: String(localized: "Starts and stops with trip dates"), symbol: "calendar", color: .accentColor)
                    : TileRow(String(localized: "Everyday"), subtitle: String(localized: "All other days"), symbol: "house", color: .kin)
            }
        case .choices:
            break
        case .places:
            let summary = FootprintFormat.places(content.places)
            cell.contentConfiguration = UIHostingConfiguration {
                TileRow(String(localized: "Frequent Places"), subtitle: summary, symbol: "mappin", color: .accentColor, chevron: true)
            }
        case .pause:
            pauseSwitch.isOn = content.settings.pauseWhenStill
            pauseSwitch.isEnabled = pro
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
        case .lifetime:
            break
        }
    }

    private func card() -> UIBackgroundConfiguration {
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .cardBackground
        return background
    }

    private func chooseEveryday(_ precision: TrackPrecision?) {
        let turningOn = recorder.settings.everyday == nil && precision != nil
        recorder.settings.everyday = precision
        if turningOn, recorder.authorization != .authorizedAlways { FootprintIntro.present(for: nil, from: self) }
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .pro, .lifetime, .places, .location, .motion, .clear: true
        default: false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .pro: present(PaywallViewController(context: .settings(.pro)), animated: true)
        case .lifetime: navigationController?.pushViewController(LifetimeMapViewController(), animated: true)
        case .places: navigationController?.pushViewController(FrequentPlacesViewController(), animated: true)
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

    private func confirmClear() {
        let alert = UIAlertController(title: String(localized: "Clear all footprints on this iPhone?"),
                                      message: String(localized: "Tracks, frequent places and your lifetime cities are removed. Cities you checked in to stay in each trip."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Clear All Footprints"), style: .destructive) { [weak self] _ in self?.recorder.clearAll() })
        present(alert, animated: true)
    }
}
