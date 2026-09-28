import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor
enum JoinCoordinator {
    @discardableResult
    static func open(_ url: URL, in navigation: UINavigationController?) -> Bool {
        guard let token = AppServices.joinToken(from: url), let navigation else { return false }
        join(token: token, in: navigation)
        return true
    }

    static func join(token: String, in navigation: UINavigationController) {
        let progress = UIAlertController(title: "正在加入账本…", message: nil, preferredStyle: .alert)
        (navigation.presentedViewController ?? navigation).present(progress, animated: true)
        Task {
            do {
                let ledgerId = try await AppServices.sync.join(token: token)
                AppServices.startSyncIfNeeded()
                guard let ledger = try await AppServices.store.writer.read({ try Ledger.fetchOne($0, key: ledgerId.description) }) else {
                    throw AgentStoreError.invalidMessage
                }
                progress.dismiss(animated: true) {
                    navigation.popToRootViewController(animated: false)
                    navigation.pushViewController(ActivityViewController(ledger: ledger), animated: true)
                }
            } catch {
                progress.dismiss(animated: true) {
                    let alert = UIAlertController(title: "无法加入账本", message: AppServices.syncMessage(for: error), preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: "好", style: .cancel))
                    navigation.present(alert, animated: true)
                }
            }
        }
    }
}
