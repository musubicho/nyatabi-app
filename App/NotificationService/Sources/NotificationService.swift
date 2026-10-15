import Intents
import Synchronization
import UIKit
import UserNotifications

// The donation callback and the time-limit callback can race on different queues; the lock makes sure the system gets one answer.
final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    private let pending = Mutex<(request: UNNotificationRequest?, handler: ((UNNotificationContent) -> Void)?)>((nil, nil))

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        if let ledgerId = request.content.userInfo["ledgerId"] as? String, LedgerLockPreferences.ids.contains(ledgerId),
           let content = request.content.mutableCopy() as? UNMutableNotificationContent {
            content.body = String(localized: "New message in a locked ledger. Open Nyatabi to view it.")
            content.subtitle = ""
            content.attachments = []
            contentHandler(content)
            return
        }
        pending.withLock { $0 = (request, contentHandler) }
        guard let message = GroupPushMessage(request.content) else { return finish(request.content) }
        let intent = message.intent
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        interaction.donate { [weak self] _ in
            let updated = try? message.content(from: request.content).updating(from: intent)
            self?.finish(updated ?? request.content)
        }
    }

    override func serviceExtensionTimeWillExpire() {
        pending.withLock { state in
            if let request = state.request { state.handler?(request.content) }
            state.handler = nil
        }
    }

    private func finish(_ content: UNNotificationContent) {
        pending.withLock { state in
            state.handler?(content)
            state.handler = nil
        }
    }
}
