import GRDB
import LedgerDomain
import UIKit
import UserNotifications

@MainActor enum CompanionRoute {
    private static var pending: EntityID?

    static func open(_ ledgerId: EntityID) {
        pending = ledgerId
        let navigation = UIApplication.shared.connectedScenes.lazy
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController as? UINavigationController }.first
        run(in: navigation)
    }

    static func run(in navigation: UINavigationController?) {
        guard let ledgerId = pending, let navigation, let home = navigation.viewControllers.first as? HomeViewController else { return }
        if LedgerAccess.shared.isLocked(ledgerId) {
            Task { @MainActor in
                guard await LedgerAccess.shared.require([ledgerId]), pending == ledgerId else { return }
                run(in: navigation)
            }
            return
        }
        pending = nil
        guard let ledger = try? AppServices.store.writer.read({ try Ledger.filter(keys: [ledgerId.description]).fetchOne($0) }), ledger.deletedAt == nil else { return }
        navigation.presentedViewController?.dismiss(animated: false)
        UserDefaults.standard.set(ledger.id.description, forKey: "lastOpenedLedger")
        let controller = LedgerViewController(ledger: ledger)
        navigation.setViewControllers([home, controller], animated: false)
        controller.loadViewIfNeeded()
        controller.openJourneyMap(companions: true)
    }

    // Asked the first time a companions map opens, so the "is viewing your location" notice can reach this phone.
    static func requestNotificationsIfNeeded() {
        #if DEBUG
        if PromoScene.launched != nil { return }
        #endif
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            await PushNotifications.shared.refresh()
        }
    }
}
