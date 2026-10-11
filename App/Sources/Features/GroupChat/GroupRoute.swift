import GRDB
import LedgerDomain
import UIKit

@MainActor enum GroupRoute {
    private static var pending: (ledgerId: EntityID, message: EntityID?)?

    static func open(_ ledgerId: EntityID, message: EntityID?) {
        pending = (ledgerId, message)
        run(in: appWindow?.rootViewController as? UINavigationController)
    }

    static func run(in navigation: UINavigationController?) {
        guard let (ledgerId, message) = pending, let navigation, let home = navigation.viewControllers.first as? HomeViewController else { return }
        if LedgerAccess.shared.isLocked(ledgerId) {
            Task { @MainActor in
                guard await LedgerAccess.shared.require([ledgerId]), pending?.ledgerId == ledgerId else { return }
                run(in: navigation)
            }
            return
        }
        pending = nil
        guard let ledger = ledger(ledgerId) else { return }
        navigation.presentedViewController?.dismiss(animated: false)
        UserDefaults.standard.set(ledger.id.description, forKey: "lastOpenedLedger")
        navigation.setViewControllers([home, LedgerViewController(ledger: ledger), GroupChatViewController(ledger: ledger, focus: message)], animated: false)
    }

    static func push(_ ledgerId: EntityID, message: EntityID?) {
        if LedgerAccess.shared.isLocked(ledgerId) {
            Task { @MainActor in
                guard await LedgerAccess.shared.require([ledgerId]) else { return }
                push(ledgerId, message: message)
            }
            return
        }
        guard let ledger = ledger(ledgerId), let top = topController() else { return }
        if let chat = top as? GroupChatViewController, chat.ledger.id == ledgerId { return chat.focus(on: message) }
        let chat = GroupChatViewController(ledger: ledger, focus: message)
        if let navigation = top.navigationController {
            navigation.pushViewController(chat, animated: true)
        } else {
            top.present(UINavigationController(rootViewController: chat), animated: true)
        }
    }

    private static func ledger(_ id: EntityID) -> Ledger? {
        guard let ledger = try? AppServices.store.writer.read({ try Ledger.fetchOne($0, key: id.description) }), ledger.deletedAt == nil else { return nil }
        return ledger
    }

    // A tap on the banner can make the toast's overlay window key, so routes look for the app's own window instead of the key one.
    private static var appWindow: UIWindow? {
        UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.windowLevel == .normal && !($0 is PassthroughWindow) }
    }

    private static func topController() -> UIViewController? {
        guard var controller = appWindow?.rootViewController else { return nil }
        while true {
            if let presented = controller.presentedViewController, !presented.isBeingDismissed, !(presented is UIAlertController) {
                controller = presented
            } else if let navigation = controller as? UINavigationController, let top = navigation.topViewController {
                controller = top
            } else {
                return controller
            }
        }
    }
}
