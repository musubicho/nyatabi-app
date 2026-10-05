import UIKit
import LedgerSync

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var connection: Task<Void, Never>?

    static func showRestoreProgress() {
        for scene in UIApplication.shared.connectedScenes {
            guard let delegate = scene.delegate as? SceneDelegate, let window = delegate.window else { continue }
            let loading = UIViewController()
            loading.view.backgroundColor = .pageBackground
            let label = UILabel()
            label.text = String(localized: "Restoring your data…")
            label.font = .preferredFont(forTextStyle: .body)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            label.textAlignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            let spinner = UIActivityIndicatorView(style: .large)
            spinner.startAnimating()
            let stack = UIStackView(arrangedSubviews: [spinner, label])
            stack.axis = .vertical
            stack.spacing = 16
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
            delegate.window?.rootViewController = NavigationController(rootViewController: AppServices.needsDataRecovery ? BackupViewController() : HomeViewController())
        }
        AppServices.startSyncIfNeeded()
        Task { await BackupModel.shared.start() }
        Task { await AccountModel.resume() }
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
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
        connection = Task {
            await DeveloperMode.prepare()
            connect(window, options: connectionOptions)
        }
    }

    private func connect(_ window: UIWindow, options connectionOptions: UIScene.ConnectionOptions) {
        _ = AppServices.store
        let navigation = NavigationController(rootViewController: AppServices.needsDataRecovery ? BackupViewController() : HomeViewController())
        window.rootViewController = navigation
        AppServices.startSyncIfNeeded()
        Task { await BackupModel.shared.start() }
        guard !AppServices.needsDataRecovery else { return }
        if let response = connectionOptions.notificationResponse { PushNotifications.shared.receive(response) }
        let url = connectionOptions.urlContexts.first?.url ?? connectionOptions.userActivities.first?.webpageURL
        let joining = url.map { JoinCoordinator.open($0, in: navigation) } ?? false
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if !joining, !arguments.contains("-debug-open") { FirstLaunch.begin(in: navigation) }
        if let index = arguments.firstIndex(of: "-debug-open") {
            let debug = DebugViewController()
            navigation.pushViewController(debug, animated: false)
            if arguments.indices.contains(index + 1), !arguments[index + 1].hasPrefix("-") {
                debug.open(arguments[index + 1])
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
            JoinCoordinator.open(url, in: window?.rootViewController as? UINavigationController)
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
        Task {
            await connection?.value
            guard !AppServices.isRestoring, !AppServices.needsDataRecovery else { return }
            await BackupModel.shared.start()
            await PushNotifications.shared.refresh()
            await PushNotifications.shared.openPending()
        }
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        Task {
            await connection?.value
            guard !AppServices.isRestoring, !AppServices.needsDataRecovery else { return }
            await AppServices.sync.syncAll()
            await AccountModel.resume()
            guard !AppServices.isRestoring, !AppServices.needsDataRecovery else { return }
            if (try? AppServices.store.backupRecoveryPending()) == false, let token = AISource.sessionToken, await AIPrivacy.shared.allowsCloud() {
                await CloudExecution.resumeAll(store: AppServices.store, relay: AppServices.relay, socket: AppServices.agentSocket,
                                               sync: AppServices.sync, token: token)
            }
        }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        guard !AppServices.isRestoring, !AppServices.needsDataRecovery else { return }
        let background = BackgroundTask(name: "cloud-handoff")
        Task {
            await connection?.value
            await BackupModel.shared.start()
            await CloudExecution.enteredBackground()
            background.end()
        }
    }
}

final class NavigationController: UINavigationController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        navigationBar.largeTitleTextAttributes = [.font: Self.rounded(.largeTitle, weight: .bold)]
        navigationBar.titleTextAttributes = [.font: Self.rounded(.headline, weight: .semibold)]
    }

    private static func rounded(_ style: UIFont.TextStyle, weight: UIFont.Weight) -> UIFont {
        let size = UIFont.preferredFont(forTextStyle: style).pointSize
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        return UIFont(descriptor: font.fontDescriptor.withDesign(.rounded) ?? font.fontDescriptor, size: size)
    }

    override func pushViewController(_ viewController: UIViewController, animated: Bool) {
        topViewController?.navigationItem.backButtonDisplayMode = .minimal
        super.pushViewController(viewController, animated: animated)
    }
}

@MainActor
private final class BackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
