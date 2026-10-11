import Foundation
import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        guard let ledgerId = request.content.userInfo["ledgerId"] as? String, LedgerLockPreferences.ids.contains(ledgerId),
              let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
            return contentHandler(request.content)
        }
        content.body = String(localized: "New message in a locked ledger. Open Nyatabi to view it.")
        content.subtitle = ""
        content.attachments = []
        contentHandler(content)
    }
}
