import GRDB
import UIKit

@main
final class ClipAppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        true
    }
}

final class ClipSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var flow: ClipFlow?
    private var typography: AppTypographyScene?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        typography = AppTypographyScene(windowScene)
        let window = UIWindow(windowScene: windowScene)
        window.maximumContentSizeCategory = AppTypography.maximumCategory
        window.backgroundColor = .pageBackground
        let navigation = UINavigationController()
        navigation.navigationBar.prefersLargeTitles = true
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        self.window = window
        let flow = ClipFlow(navigation: navigation)
        self.flow = flow
        let activity = connectionOptions.userActivities.first { $0.activityType == NSUserActivityTypeBrowsingWeb }
        flow.start(url: activity?.webpageURL ?? connectionOptions.urlContexts.first?.url ?? Self.debugURL)
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        NotificationCenter.default.post(name: Database.suspendNotification, object: nil)
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        NotificationCenter.default.post(name: Database.resumeNotification, object: nil)
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard let url = userActivity.webpageURL else { return }
        flow?.start(url: url)
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let url = URLContexts.first?.url else { return }
        flow?.start(url: url)
    }

    private static var debugURL: URL? {
        #if DEBUG
        ProcessInfo.processInfo.environment["_XCAppClipURL"].flatMap { URL(string: $0) }
        #else
        nil
        #endif
    }
}
