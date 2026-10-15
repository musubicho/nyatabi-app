import Intents
import UIKit
import UserNotifications

struct GroupPushMessage {
    struct Person {
        var id: String
        var name: String
        var avatar: String?
    }

    static let agentParticipantId = "agent"
    static let agentMessageKey = "GROUP_AGENT_MESSAGE"
    static let agentCardKey = "GROUP_AGENT_CARD"

    var ledgerId: String
    var ledgerName: String?
    var sender: Person
    var members: [Person]
    var isAgent: Bool
    private var locKey: String?
    private var locArgs: [String]

    init?(_ content: UNNotificationContent) {
        let info = content.userInfo
        guard info["kind"] as? String == "groupMessage", let ledgerId = info["ledgerId"] as? String,
              let sender = (info["sender"] as? [String: Any]).flatMap(Self.person) else { return nil }
        let alert = (info["aps"] as? [String: Any])?["alert"] as? [String: Any]
        locKey = alert?["loc-key"] as? String
        locArgs = alert?["loc-args"] as? [String] ?? []
        isAgent = sender.id == Self.agentParticipantId || [Self.agentMessageKey, Self.agentCardKey].contains(locKey)
        self.ledgerId = ledgerId
        ledgerName = info["ledgerName"] as? String
        self.sender = isAgent ? Person(id: sender.id, name: String(localized: "Musubi"), avatar: nil) : sender
        members = (info["members"] as? [[String: Any]])?.compactMap(Self.person) ?? []
    }

    var avatar: UIImage {
        isAgent ? AvatarArtwork.image(name: sender.name, sticker: UIImage(named: "onigiri-cloud"))
            : AvatarArtwork.image(name: sender.name, avatar: sender.avatar)
    }

    var intent: INSendMessageIntent {
        let avatar = avatar.pngData()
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
        copy.body = body(from: original.body)
        return copy
    }

    private func body(from original: String) -> String {
        switch locKey {
        case Self.agentMessageKey where !locArgs.isEmpty: return locArgs[0]
        case Self.agentCardKey: return String(localized: "Sent a suggestion")
        default:
            for separator in [": ", "："] where original.hasPrefix(sender.name + separator) {
                return String(original.dropFirst(sender.name.count + separator.count))
            }
            return original
        }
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
