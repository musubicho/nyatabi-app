import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-debug-fresh") {
            UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
            try? FileManager.default.removeItem(at: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
        }
        if let index = arguments.firstIndex(of: "-account-session"), arguments.indices.contains(index + 1) {
            Keychain.write(arguments[index + 1], account: AccountModel.sessionKey)
        }
        if arguments.contains("-account-signed-out") {
            Keychain.write("", account: AccountModel.sessionKey)
            Keychain.write("", account: LobeHub.refreshAccount)
        }
        #endif
        BillingModel.shared.start()
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
    }
}
