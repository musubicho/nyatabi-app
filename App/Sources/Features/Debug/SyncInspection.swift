import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

@MainActor
enum SyncInspection {
    static func refresh() {
        let inspector = SyncInspector.shared
        inspector.configure(screen: currentScreen, ledgerName: ledgerName)
        inspector.isEnabled = DeveloperMode.isEnabled
        SocketOverlay.shared.update()
    }

    static func currentScreen() -> String? {
        let window = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard var controller = window?.rootViewController else { return nil }
        while let next = child(of: controller) { controller = next }
        return name(of: controller)
    }

    private static func child(of controller: UIViewController) -> UIViewController? {
        if let presented = controller.presentedViewController, !presented.isBeingDismissed { return presented }
        if let navigation = controller as? UINavigationController { return navigation.topViewController }
        if let tabs = controller as? UITabBarController { return tabs.selectedViewController }
        return nil
    }

    private static func name(of controller: UIViewController) -> String {
        var type = String(describing: Swift.type(of: controller))
        if let open = type.firstIndex(of: "<"), type.hasSuffix(">") { type = String(type[type.index(after: open)..<type.index(before: type.endIndex)]) }
        for suffix in ["HostingController", "ViewController", "View"] where type.hasSuffix(suffix) && type.count > suffix.count {
            type.removeLast(suffix.count)
            break
        }
        guard let title = controller.navigationItem.title ?? controller.title, !title.isEmpty, title != type else { return type }
        return "\(type) · \(title)"
    }

    private nonisolated static func ledgerName(_ id: EntityID) -> String? {
        try? AppServices.store.writer.read { try Ledger.fetchOne($0, key: id.description)?.name }
    }
}
