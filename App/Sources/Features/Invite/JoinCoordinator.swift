import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor
enum JoinCoordinator {
    @discardableResult
    static func open(_ url: URL, in navigation: UINavigationController?) -> Bool {
        guard !DeveloperMode.isSandbox, let navigation else { return false }
        if let token = JourneyShareLink.token(from: url) {
            let show = { navigation.pushViewController(JourneyShareViewController(token: token, baseURL: AppServices.relay.baseURL), animated: true) }
            if navigation.presentedViewController != nil { navigation.dismiss(animated: false, completion: show) } else { show() }
            return true
        }
        guard let token = JoinLink.token(from: url) else { return false }
        join(token: token, in: navigation)
        return true
    }

    static func join(token: String, in navigation: UINavigationController) {
        guard ServerUpgradeNotice.requireServerFeatures() else { return }
        let wasDone = FirstLaunch.done
        FirstLaunch.finish { start(token: token, in: navigation, firstLaunch: !wasDone) }
    }

    private static func start(token: String, in navigation: UINavigationController, firstLaunch: Bool) {
        let progress = UIAlertController(title: String(localized: "Joining…"), message: nil, preferredStyle: .alert)
        (navigation.presentedViewController ?? navigation).present(progress, animated: true)
        Task {
            do {
                AppServices.startSync()
                let ledgerId = try await AppServices.sync.join(token: token)
                guard let ledger = try await AppServices.store.writer.read({ try Ledger.fetchOne($0, key: ledgerId.description) }) else {
                    throw AgentStoreError.invalidMessage(.joinedLedgerMissing)
                }
                progress.dismiss(animated: true) {
                    navigation.popToRootViewController(animated: false)
                    navigation.pushViewController(LedgerViewController(ledger: ledger), animated: true)
                }
            } catch {
                progress.dismiss(animated: true) {
                    let alert = UIAlertController(title: String(localized: "Couldn't join"), message: AppServices.syncMessage(for: error), preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel) { _ in
                        guard firstLaunch else { return }
                        FirstLaunch.done = false
                        FirstLaunch.begin(in: navigation)
                    })
                    navigation.present(alert, animated: true)
                }
            }
        }
    }
}
