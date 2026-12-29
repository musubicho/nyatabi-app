import Foundation
import LedgerPersistence
import UIKit

extension ChatViewController {
    // An open_screen card from an older reply: show_card's <OpenScreen> replaced it, so it shows only where it pointed, without a button.
    func openScreenConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            var content = UIListContentConfiguration.cell()
            content.text = openScreenPath(message)
            content.textProperties.font = .appPreferredFont(forTextStyle: .subheadline)
            content.textProperties.color = .secondaryLabel
            cell.contentConfiguration = content
        }
    }

    private func openScreenPath(_ message: Message) -> String {
        let payload = message.payload.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        let settings = String(localized: "Settings")
        guard let screen = (payload?["screen"] as? String).flatMap(SettingsScreen.init(rawValue:)) else { return settings }
        let title = SettingsRoute.title(screen, ledger: session.scope.ledger)
        return screen == .settings || !screen.rawValue.hasPrefix("settings.") ? title : String(localized: "\(settings) › \(title)")
    }
}
