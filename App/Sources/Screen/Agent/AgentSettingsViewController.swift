import GRDB
import LedgerPersistence
import UIKit

final class AgentSettingsViewController: UIViewController, UICollectionViewDelegate {
    enum Section: Hashable { case profile, serverUpgrade, ai, general, privacy, help, about, developer }
    enum Item: Hashable {
        case profile, login, ai, pro, usage, heroCloud, retry, memory
        case footprint, tripView, widgets, liveActivities, weatherReminders, siri, dictation, language, experiments, privacy, storage, backup, dataUpdates, diagnostics, version, licenses, developer, serverUpgrade
    }

    struct Row {
        var title: String
        var subtitle: String?
        var symbol: String?
        var image: UIImage?
        var value: String?
        var identifier: String?
        var enabled = true
        var disclosure = true
        var menu: UIMenu?
        var isError = false
    }

    let account = AccountModel.shared
    let billing = BillingModel.shared
    var profile: Profile?
    var ledgerCount = 0
    var storageBytes: Int64?
    var showsCloudUsage = true
    var hero = AgentSettingsHeroCell.Content()
    var rows: [Item: Row] = [:]
    var headers: [Section: String] = [:]
    var footers: [Section: String] = [:]
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private let aiSwitch = UISwitch()
    private var profileTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var storageTask: Task<Void, Never>?
    private var defaultsObserver: NSObjectProtocol?

    init() {
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Settings")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    isolated deinit {
        profileTask?.cancel()
        refreshTask?.cancel()
        storageTask?.cancel()
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        aiSwitch.accessibilityLabel = String(localized: "AI Features")
        aiSwitch.accessibilityIdentifier = "ai-enabled"
        aiSwitch.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            AIPreference.shared.isEnabled = aiSwitch.isOn
        }, for: .valueChanged)
        setUpCollectionView()
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setNeedsUpdateProperties() }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        clearSelection(animated: animated)
        navigationItem.leftBarButtonItem = nil
        if presentingViewController != nil, navigationController?.viewControllers.first === self {
            let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
            close.accessibilityIdentifier = "settings-close"
            navigationItem.leftBarButtonItem = close
        }
        observeProfile()
        refreshTask?.cancel()
        storageTask?.cancel()
        storageTask = Task { [weak self] in
            let bytes = await StorageSnapshot.load().total
            guard !Task.isCancelled else { return }
            self?.storageBytes = bytes
            self?.setNeedsUpdateProperties()
        }
        if AISource.current != .local {
            refreshTask = Task { [billing] in
                billing.start()
                await billing.refresh()
            }
        }
        setNeedsUpdateProperties()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        profileTask?.cancel()
        profileTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        storageTask?.cancel()
        storageTask = nil
    }

    override func updateProperties() {
        super.updateProperties()
        aiSwitch.setOn(AIPreference.shared.isEnabled, animated: false)
        let previousHeaders = headers
        let previousFooters = footers
        let snapshot = makeSnapshot()
        let captionsChanged = previousHeaders != headers || previousFooters != footers
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        var updated = snapshot
        updated.reconfigureItems(snapshot.itemIdentifiers.filter { existing.contains($0) })
        dataSource.apply(updated, animatingDifferences: false) { [weak self] in
            self?.refreshCaptions()
            if captionsChanged { self?.collectionView.collectionViewLayout.invalidateLayout() }
        }
    }

    private func observeProfile() {
        guard profileTask == nil else { return }
        let actorId = AppServices.actorId
        let store = AppServices.store
        profileTask = Task { [weak self] in
            let changes = ValueObservation.tracking { database in
                try Profile.fetchOne(database, key: actorId)
            }.values(in: store.writer)
            do {
                for try await profile in changes {
                    guard !Task.isCancelled, let self else { return }
                    self.profile = profile
                    ledgerCount = (try? store.ownedActiveLedgers().count) ?? 0
                    setNeedsUpdateProperties()
                }
            } catch {}
        }
    }

    private func setUpCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [unowned self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            configuration.backgroundColor = .pageBackground
            let section = dataSource.sectionIdentifier(for: index)
            configuration.headerMode = section.flatMap { headers[$0] } == nil ? .none : .supplementary
            configuration.footerMode = section.flatMap { footers[$0] } == nil ? .none : .supplementary
            let result = NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
            result.contentInsets.top = Spacing.s
            result.contentInsets.bottom = Spacing.s
            return result
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .pageBackground
        collectionView.accessibilityIdentifier = "settings-content"
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let registration = UICollectionView.CellRegistration<AgentSettingsCell, Item> { [unowned self] cell, _, item in
            guard let row = rows[item] else { return }
            cell.configure(row, control: control(for: item)) { [weak self] in self?.open(item) }
        }
        let accountHero = UICollectionView.CellRegistration<AgentSettingsHeroCell, Item> { [unowned self] cell, _, _ in
            cell.configure(hero) { [weak self] in self?.open($0) }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, indexPath, item in
            if item == .profile { return view.dequeueConfiguredReusableCell(using: accountHero, for: indexPath, item: item) }
            return view.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: item)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [unowned self] cell, kind, indexPath in
            configureCaption(cell, kind: kind, indexPath: indexPath)
        }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { [unowned self] cell, kind, indexPath in
            configureCaption(cell, kind: kind, indexPath: indexPath)
        }
        dataSource.supplementaryViewProvider = { view, kind, indexPath in
            view.dequeueConfiguredReusableSupplementary(using: kind == UICollectionView.elementKindSectionHeader ? header : footer, for: indexPath)
        }
    }

    private func control(for item: Item) -> UIView? {
        switch item {
        case .ai: aiSwitch
        default: nil
        }
    }

    private func configureCaption(_ cell: UICollectionViewListCell, kind: String, indexPath: IndexPath) {
        guard let section = dataSource.sectionIdentifier(for: indexPath.section) else { return }
        let isHeader = kind == UICollectionView.elementKindSectionHeader
        var configuration: UIListContentConfiguration = isHeader ? .header() : .footer()
        configuration.text = isHeader ? headers[section] : footers[section]
        cell.contentConfiguration = configuration
    }

    private func refreshCaptions() {
        for kind in [UICollectionView.elementKindSectionHeader, UICollectionView.elementKindSectionFooter] {
            for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind) {
                if let cell = collectionView.supplementaryView(forElementKind: kind, at: indexPath) as? UICollectionViewListCell {
                    configureCaption(cell, kind: kind, indexPath: indexPath)
                }
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath), let row = rows[item] else { return false }
        return row.enabled && row.disclosure && row.menu == nil
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        open(item)
        if navigationController?.topViewController === self { collectionView.deselectItem(at: indexPath, animated: true) }
    }

    func push(_ controller: UIViewController, for item: Item) {
        guard let navigationController else { return }
        if let indexPath = dataSource.indexPath(for: item) ?? (item == .usage ? dataSource.indexPath(for: .profile) : nil) {
            collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
        }
        navigationController.pushViewController(controller, animated: true)
    }

    func openHeroCloud() {
        if AISource.current == .local {
            push(LocalAISettingsViewController(), for: .profile)
        } else if !account.isSignedIn && !DeveloperMode.isSandbox {
            presentSignIn(style: .full)
        } else {
            open(.usage)
        }
    }

    private func clearSelection(animated: Bool) {
        let selected = collectionView.indexPathsForSelectedItems ?? []
        guard !selected.isEmpty else { return }
        guard let coordinator = transitionCoordinator else {
            for indexPath in selected { collectionView.deselectItem(at: indexPath, animated: animated) }
            return
        }
        coordinator.animate { [weak self] _ in
            for indexPath in selected { self?.collectionView.deselectItem(at: indexPath, animated: animated) }
        } completion: { [weak self] context in
            guard context.isCancelled else { return }
            for indexPath in selected { self?.collectionView.selectItem(at: indexPath, animated: false, scrollPosition: []) }
        }
    }
}
