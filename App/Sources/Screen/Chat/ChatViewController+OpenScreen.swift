import Foundation
import LedgerPersistence
import UIKit

extension ChatViewController {
    func openScreenConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            cell.contentConfiguration = openScreenCard(message)
        }
    }

    private func openScreenCard(_ message: Message) -> OpenScreenCardConfiguration {
        let ledger = session.scope.ledger
        let payload = message.payload.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        guard let screen = (payload?["screen"] as? String).flatMap(SettingsScreen.init(rawValue:)) else {
            return OpenScreenCardConfiguration(title: String(localized: "Settings"), onOpen: nil)
        }
        let open: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            SettingsRoute.open(screen, ledger: ledger, from: self)
        }
        return OpenScreenCardConfiguration(title: SettingsRoute.title(screen, ledger: ledger), onOpen: open)
    }
}
