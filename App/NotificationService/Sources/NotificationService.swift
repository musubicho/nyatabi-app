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

struct GroupPushMessage {
    struct Person {
        var id: String
        var name: String
        var avatar: String?
    }

    var ledgerId: String
    var ledgerName: String?
    var sender: Person
    var members: [Person]

    init?(_ content: UNNotificationContent) {
        let info = content.userInfo
        guard info["kind"] as? String == "groupMessage", let ledgerId = info["ledgerId"] as? String,
              let sender = (info["sender"] as? [String: Any]).flatMap(Self.person) else { return nil }
        self.ledgerId = ledgerId
        ledgerName = info["ledgerName"] as? String
        self.sender = sender
        members = (info["members"] as? [[String: Any]])?.compactMap(Self.person) ?? []
    }

    var intent: INSendMessageIntent {
        let avatar = AvatarArtwork.image(name: sender.name, avatar: sender.avatar).pngData()
        let intent = INSendMessageIntent(
            recipients: members.map { Self.inPerson($0, image: nil) }, outgoingMessageType: .outgoingMessageText, content: nil,
            speakableGroupName: ledgerName.map { INSpeakableString(spokenPhrase: $0) }, conversationIdentifier: "group-\(ledgerId)",
            serviceName: nil, sender: Self.inPerson(sender, image: avatar), attachments: nil)
        // With more than one recipient iOS draws the conversation's image, not the sender's; without one it falls back to the app icon.
        if let avatar, intent.speakableGroupName != nil { intent.setImage(INImage(imageData: avatar), forParameterNamed: \.speakableGroupName) }
        return intent
    }

    func content(from original: UNNotificationContent) -> UNNotificationContent {
        guard let copy = original.mutableCopy() as? UNMutableNotificationContent else { return original }
        let prefix = "\(sender.name): "
        if copy.body.hasPrefix(prefix) { copy.body = String(copy.body.dropFirst(prefix.count)) }
        return copy
    }

    private static func person(_ row: [String: Any]) -> Person? {
        guard let id = row["id"] as? String, let name = row["name"] as? String else { return nil }
        return Person(id: id, name: name, avatar: row["avatar"] as? String)
    }

    private static func inPerson(_ person: Person, image: Data?) -> INPerson {
        INPerson(personHandle: INPersonHandle(value: person.id, type: .unknown), nameComponents: nil, displayName: person.name,
                 image: image.map { INImage(imageData: $0) }, contactIdentifier: nil, customIdentifier: person.id)
    }
}
