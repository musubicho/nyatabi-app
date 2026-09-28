import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        let navigation = NavigationController(rootViewController: LedgerListViewController())
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        self.window = window
        AgentMemoryExtractor.shared.start()
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-debug-open") {
            let debug = DebugViewController()
            navigation.pushViewController(debug, animated: false)
            if arguments.indices.contains(index + 1), !arguments[index + 1].hasPrefix("-") {
                debug.open(arguments[index + 1])
            }
        }
        #endif
    }
}

final class NavigationController: UINavigationController {
    override func viewDidLoad() {
        super.viewDidLoad()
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
