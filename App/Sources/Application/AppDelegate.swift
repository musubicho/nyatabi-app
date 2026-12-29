import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        #if DEBUG
        PromoScene.printCatalogIfRequested()
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-debug-fresh") {
            UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "")
            try? FileManager.default.removeItem(at: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
            Keychain.write("", account: AIPrivacy.cloudGrantKey)
        }
        if let index = arguments.firstIndex(of: "-account-session"), arguments.indices.contains(index + 1) {
            Keychain.write(arguments[index + 1], account: AccountModel.sessionKey)
            let provider = arguments.firstIndex(of: "-account-provider").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
            Keychain.write(provider ?? AccountModel.Provider.apple.rawValue, account: AccountModel.providerKey)
            Keychain.write("", account: LobeHub.refreshAccount)
        }
        if let index = arguments.firstIndex(of: "-developer-server"), arguments.indices.contains(index + 1) {
            DeveloperMode.setServer(arguments[index + 1])
        }
        if arguments.contains("-account-signed-out") {
            Keychain.write("", account: AccountModel.sessionKey)
            Keychain.write("", account: AccountModel.providerKey)
            Keychain.write("", account: LobeHub.refreshAccount)
        }
        #endif
        ClipHandover.adoptIfPresent()
        PushNotifications.shared.start()
        FootprintTerminationNotice.clear()
        Task {
            await DeveloperMode.prepare()
            CompanionLocations.shared.start()
            SpokenExpenses.shared.resume()
            FootprintRecorder.shared.start()
            WorkoutRouteImporter.shared.start()
            OutingIntentHandler.install()
            FootprintSorting.shared.start()
            TransitTracker.shared.start()
            if !AppServices.needsDataRecovery { WidgetSnapshotWriter.shared.start() }
            BillingModel.shared.start()
        }
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        FootprintTerminationNotice.post()
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushNotifications.shared.registered(deviceToken)
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
    }
}
