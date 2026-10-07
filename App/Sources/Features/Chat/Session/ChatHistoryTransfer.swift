import Foundation
import LedgerSync
import UIKit

@MainActor
enum ChatHistoryTransfer {
    static func confirm(_ transfer: ChatTransfer) async -> Bool? {
        guard UIApplication.shared.applicationState == .active,
              var presenter = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
        else { return nil }
        while let presented = presenter.presentedViewController { presenter = presented }
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: String(localized: "Send your chats to your new device?"),
                                          message: String(localized: "A device just signed in to your account. Your chats go to it through Nyatabi's server and are deleted there once it has them."),
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "Not Now"), style: .cancel) { _ in continuation.resume(returning: false) })
            alert.addAction(UIAlertAction(title: String(localized: "Send"), style: .default) { _ in continuation.resume(returning: true) })
            presenter.present(alert, animated: true)
        }
    }

    static func requestIfNew(_ account: RelayAccount) async {
        let key = "chatHistoryRequested.\(account.userId)"
        guard account.deviceIds.count > 1, !UserDefaults.standard.bool(forKey: key), (try? AppServices.store.hasChatHistory()) == false,
              (try? await AppServices.chat.requestHistory()) != nil else { return }
        UserDefaults.standard.set(true, forKey: key)
    }
}
