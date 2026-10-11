import CoreGraphics
import Foundation
import LedgerDomain
import LedgerPersistence

struct GroupRow: Hashable {
    enum Status: Hashable {
        case sent, sending, failed(String)
    }

    struct Quote: Hashable {
        var name: String
        var text: String
    }

    struct Reaction: Hashable {
        var emoji: String
        var count: Int
        var mine: Bool
    }

    enum Picture: Hashable {
        case remote(GroupImage)
        case local(GroupDraftImage, directory: URL)

        var size: CGSize {
            switch self {
            case let .remote(image): CGSize(width: image.width, height: image.height)
            case let .local(image, _): CGSize(width: image.width, height: image.height)
            }
        }
    }

    var id: EntityID
    var ledgerId: EntityID
    var mine: Bool
    var sender: String
    var avatar: String?
    var showsSender = true
    var body: String
    var mentionNames: [String] = []
    var pictures: [Picture] = []
    var quote: Quote?
    var reactions: [Reaction] = []
    var edited = false
    var recalled = false
    var status = Status.sent

    static let emoji = ["👍", "❤️", "😂", "😮", "😢", "🙏"]

    static func preview(of message: GroupMessage) -> String {
        if message.isRecalled { return String(localized: "Message recalled") }
        if !message.body.isEmpty { return message.body }
        return message.images.count > 1 ? String(localized: "\(message.images.count) photos") : String(localized: "Photo")
    }

    init(message: GroupMessage, people: GroupPeople, me: GroupIdentity, quoted: GroupMessage?) {
        let sender = people.participants[message.senderParticipantId]
        id = message.id
        ledgerId = message.ledgerId
        mine = message.isMine(me)
        self.sender = people.name(of: message)
        avatar = sender?.avatar
        body = message.body
        mentionNames = message.mentions.compactMap { people.participants[$0]?.name }
        pictures = message.images.map(Picture.remote)
        quote = quoted.map { Quote(name: $0.isMine(me) ? String(localized: "You") : people.name(of: $0), text: Self.preview(of: $0)) }
        reactions = Self.emoji.compactMap { emoji in
            guard let who = message.reactions[emoji], !who.isEmpty else { return nil }
            return Reaction(emoji: emoji, count: who.count, mine: people.me.map(who.contains) ?? false)
        }
        edited = message.editedAt != nil
        recalled = message.isRecalled
    }

    init(draft: GroupDraft, people: GroupPeople, me: GroupIdentity, directory: URL, quoted: GroupMessage?) {
        id = draft.id
        ledgerId = draft.ledgerId
        mine = true
        sender = draft.senderName
        avatar = people.participants[draft.participantId]?.avatar
        body = draft.body
        mentionNames = draft.mentions.compactMap { people.participants[$0]?.name }
        pictures = draft.images.map { .local($0, directory: directory) }
        quote = quoted.map { Quote(name: $0.isMine(me) ? String(localized: "You") : people.name(of: $0), text: Self.preview(of: $0)) }
        status = draft.state == .failed ? .failed(draft.error ?? "FAILED") : .sending
    }
}
