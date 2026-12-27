import UIKit
import LedgerDomain
import LedgerSync

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var connection: Task<Void, Never>?
    private var typography: AppTypographyScene?
    private let privacyCover = LedgerPrivacyCover()

    var canShowServerUpgradeNotice: Bool {
        !privacyCover.isVisible && !LedgerAccess.shared.authenticating && !AppServices.isRestoring && !AppServices.needsDataRecovery
    }

    static func showRestoreProgress() {
        for scene in UIApplication.shared.connectedScenes {
            guard let delegate = scene.delegate as? SceneDelegate, let window = delegate.window else { continue }
            let loading = UIViewController()
            loading.view.backgroundColor = .pageBackground
            let label = UILabel()
            label.text = String(localized: "Restoring your data…")
            label.font = .appPreferredFont(forTextStyle: .body)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            label.textAlignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            let spinner = UIActivityIndicatorView(style: .large)
            spinner.startAnimating()
            let note = UILabel()
            note.text = String(localized: "Keep Nyatabi open. This usually takes a few seconds.")
            note.font = .appPreferredFont(forTextStyle: .footnote)
            note.textColor = .secondaryLabel
            note.adjustsFontForContentSizeCategory = true
            note.numberOfLines = 0
            note.textAlignment = .center
            let stack = UIStackView(arrangedSubviews: [spinner, label, note])
            stack.axis = .vertical
            stack.spacing = 16
            stack.setCustomSpacing(6, after: label)
            stack.translatesAutoresizingMaskIntoConstraints = false
            loading.view.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: loading.view.centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: loading.view.centerYAnchor),
                stack.widthAnchor.constraint(lessThanOrEqualTo: loading.view.widthAnchor, constant: -48),
            ])
            window.rootViewController = loading
        }
    }

    static func reloadAfterRestore() {
        for scene in UIApplication.shared.connectedScenes {
            guard let delegate = scene.delegate as? SceneDelegate else { continue }
            let navigation = NavigationController(rootViewController: AppServices.needsDataRecovery ? BackupViewController() : HomeViewController())
            navigation.spreads = true
            delegate.window?.rootViewController = navigation
        }
        Task { await BackupModel.shared.start() }
        Task {
            await ServerUpgradeNotice.check()
            guard !AppServices.relay.compatibility.requiresUpgrade else { return }
            AppServices.startSyncIfNeeded()
            await AccountModel.resume()
        }
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        typography = AppTypographyScene(windowScene)
        let window = TouchTrackingWindow(windowScene: windowScene)
        window.maximumContentSizeCategory = AppTypography.maximumCategory
        window.backgroundColor = .pageBackground
        let loading = UIViewController()
        loading.view.backgroundColor = .pageBackground
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.center = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        spinner.autoresizingMask = [.flexibleLeftMargin, .flexibleRightMargin, .flexibleTopMargin, .flexibleBottomMargin]
        loading.view.addSubview(spinner)
        spinner.startAnimating()
        window.rootViewController = loading
        window.makeKeyAndVisible()
        self.window = window
        NotificationCenter.default.addObserver(self, selector: #selector(accessChanged), name: LedgerAccess.changed, object: LedgerAccess.shared)
        NotificationCenter.default.addObserver(self, selector: #selector(widgetLinkPosted), name: WidgetStore.pendingPosted, object: nil)
        connection = Task {
            await DeveloperMode.prepare()
            connect(window, options: connectionOptions)
        }
    }

    private func connect(_ window: UIWindow, options connectionOptions: UIScene.ConnectionOptions) {
        _ = AppServices.store
        let navigation = NavigationController(rootViewController: AppServices.needsDataRecovery ? BackupViewController() : HomeViewController())
        navigation.spreads = true
        window.rootViewController = navigation
        ServerUpgradeNotice.start()
        AccountModel.watchSessionRefusals()
        ServerRefusals.watch()
        SyncInspection.refresh()
        Task { await BackupModel.shared.start() }
        guard !AppServices.needsDataRecovery else { return }
        WidgetSnapshotWriter.shared.start()
        let url = connectionOptions.urlContexts.first?.url ?? connectionOptions.userActivities.first?.webpageURL
        let joining = url.map { WidgetRoute.open($0, in: navigation) || JoinCoordinator.open($0, in: navigation) } ?? ClipHandover.openAdoptedLedger(in: navigation)
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if !joining, !arguments.contains("-debug-open"), PromoScene.launched == nil { FirstLaunch.begin(in: navigation) }
        PromoDirector.start(in: navigation)
        if let index = arguments.firstIndex(of: "-debug-open") {
            let debug = DebugViewController()
            Task {
                guard await LedgerAccess.shared.require(debug.ledgerAccessIds) else { return }
                navigation.pushViewController(debug, animated: false)
                if arguments.indices.contains(index + 1), !arguments[index + 1].hasPrefix("-") {
                    debug.open(arguments[index + 1])
                }
            }
        }
        #else
        if !joining { FirstLaunch.begin(in: navigation) }
        #endif
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let url = URLContexts.first?.url else { return }
        Task {
            await connection?.value
            let navigation = window?.rootViewController as? UINavigationController
            guard !WidgetRoute.open(url, in: navigation) else { return }
            JoinCoordinator.open(url, in: navigation)
        }
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard let url = userActivity.webpageURL else { return }
        Task {
            await connection?.value
            JoinCoordinator.open(url, in: window?.rootViewController as? UINavigationController)
        }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        if let window { privacyCover.resume(in: window) }
        Task {
            await connection?.value
            guard !AppServices.isRestoring, !AppServices.needsDataRecovery else { return }
            ShareImport.run(in: window?.rootViewController as? UINavigationController)
            SpokenExpenses.shared.resume()
            NyatabiShortcuts.updateAppShortcutParameters()
            WidgetRoute.runPending(in: window?.rootViewController as? UINavigationController)
            CompanionRoute.run(in: window?.rootViewController as? UINavigationController)
            GroupRoute.run(in: window?.rootViewController as? UINavigationController)
            WeatherRoute.run(in: window?.rootViewController as? UINavigationController)
            Task { await BackupModel.shared.start() }
            AppMigrationCoordinator.shared.resume()
            await ServerUpgradeNotice.check()
            guard !AppServices.relay.compatibility.requiresUpgrade else { return }
            AppServices.startSyncIfNeeded()
            GroupAgentSync.shared.start()
            MemoryProcessor.shared.start()
            await AppServices.sync.refreshOnForeground()
            await AccountModel.resume()
            await AppServices.group.setForeground(true)
            GroupAgentRunner.shared.refundLeftovers()
            WeatherNotices.pull()
            await PushNotifications.shared.refresh()
        }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        LedgerAccess.shared.lockAll()
        if let window, showsProtectedLedger(in: window) {
            privacyCover.promptOnResume = true
            privacyCover.show(in: window)
        }
        guard !AppServices.isRestoring, !AppServices.needsDataRecovery else { return }
        WidgetSnapshotWriter.shared.refresh()
        ChatSession.enterBackground()
        let background = BackgroundTask(name: "backup")
        Task {
            await connection?.value
            await AppServices.group.setForeground(false)
            await BackupModel.shared.start()
            background.end()
        }
        let migration = BackgroundTask(name: "migration") { AppMigrationCoordinator.shared.suspend() }
        Task {
            await connection?.value
            await AppMigrationCoordinator.shared.resume().value
            migration.end()
        }
    }

    func sceneWillResignActive(_ scene: UIScene) {
        ShareReceiptPreparation.refresh()
        // The Face ID sheet itself resigns the scene; swapping in the snapshot then would flash over the locked cover.
        guard !LedgerAccess.shared.authenticating, let window, showsProtectedLedger(in: window) else { return }
        window.endEditing(true)
        privacyCover.show(in: window)
        Toast.clear()
    }

    private func showsProtectedLedger(in window: UIWindow) -> Bool {
        !(window.rootViewController?.ledgerAccessIds ?? []).isDisjoint(with: LedgerAccess.shared.protectedIds)
    }

    @objc private func accessChanged() {
        guard let window, window.windowScene?.activationState == .foregroundActive else { return }
        privacyCover.resume(in: window)
        ServerUpgradeNotice.showIfNeeded()
    }

    @objc private func widgetLinkPosted() {
        Task {
            await connection?.value
            guard !AppServices.isRestoring, !AppServices.needsDataRecovery else { return }
            WidgetRoute.runPending(in: window?.rootViewController as? UINavigationController)
        }
    }
}

final class NavigationController: UINavigationController {
    weak var spread: SpreadViewController?
    weak var besideCover: NavigationController?
    var spreads = false {
        didSet { if spreads { delegate = self } }
    }
    var isSpread = false
    weak var systemPopDelegate: UIGestureRecognizerDelegate?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        navigationBar.largeTitleTextAttributes = [.font: Self.rounded(.largeTitle, weight: .bold)]
        navigationBar.titleTextAttributes = [.font: Self.rounded(.headline, weight: .semibold)]
    }

    private static func rounded(_ style: UIFont.TextStyle, weight: UIFont.Weight) -> UIFont {
        let size = UIFont.appPreferredFont(forTextStyle: style).pointSize
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        return UIFont(descriptor: font.fontDescriptor.withDesign(.rounded) ?? font.fontDescriptor, size: size)
    }

    override func pushViewController(_ viewController: UIViewController, animated: Bool) {
        let ids = viewController.ledgerAccessIds
        guard ids.isDisjoint(with: LedgerAccess.shared.lockedIds) else {
            let origin = topViewController
            Task { [weak self] in
                guard await LedgerAccess.shared.require(ids), let self, topViewController === origin else { return }
                pushViewController(viewController, animated: animated)
            }
            return
        }
        if let spread { return spread.route(viewController, from: self, animated: animated) }
        if besideCover != nil, viewController.spreadRole.fillsSpread { return leaveSheet(for: viewController, animated: animated) }
        if isSpread { return pushOntoSpread(viewController, animated: animated) }
        pushDirectly(viewController, animated: animated)
    }

    func pushDirectly(_ viewController: UIViewController, animated: Bool) {
        topViewController?.navigationItem.backButtonDisplayMode = .minimal
        super.pushViewController(viewController, animated: animated)
    }

    override func setViewControllers(_ viewControllers: [UIViewController], animated: Bool) {
        let ids = viewControllers.reduce(into: Set<EntityID>()) { $0.formUnion($1.ledgerAccessIds) }
        guard ids.isDisjoint(with: LedgerAccess.shared.lockedIds) else {
            Task { [weak self] in
                guard await LedgerAccess.shared.require(ids) else { return }
                self?.setViewControllers(viewControllers, animated: animated)
            }
            return
        }
        guard isSpread else { return replaceStack(viewControllers, animated: animated) }
        releaseSpreads(holding: viewControllers)
        showSpreads(of: viewControllers, animated: animated)
    }

    func replaceStack(_ viewControllers: [UIViewController], animated: Bool) {
        super.setViewControllers(viewControllers, animated: animated)
    }

    override func popToRootViewController(animated: Bool) -> [UIViewController]? {
        if let root = spread?.navigationController { return root.popToRootViewController(animated: animated) }
        return super.popToRootViewController(animated: animated)
    }

    func popToRootPage(animated: Bool) {
        _ = super.popToRootViewController(animated: animated)
    }
}

@MainActor
final class BackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(name: String, onExpire: (@MainActor () -> Void)? = nil) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated {
                onExpire?()
                self?.end()
            }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
