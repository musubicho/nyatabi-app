import UIKit
import LedgerSync

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var connection: Task<Void, Never>?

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
        let navigation = NavigationController(rootViewController: HomeViewController())
        window.rootViewController = navigation
        AppServices.startSyncIfNeeded()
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
            await PushNotifications.shared.refresh()
            await PushNotifications.shared.openPending()
        }
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        Task {
            await connection?.value
            await AppServices.sync.syncAll()
            await AccountModel.resume()
            if let token = AISource.sessionToken, await AIPrivacy.shared.allowsCloud() {
                await CloudExecution.resumeAll(store: AppServices.store, relay: AppServices.relay, socket: AppServices.agentSocket,
                                               sync: AppServices.sync, token: token)
            }
        }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        let background = BackgroundTask(name: "cloud-handoff")
        Task {
            await connection?.value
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
