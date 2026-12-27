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

    struct Invocation: Hashable {
        struct Payer: Hashable {
            var name: String?
            var points: Int
        }

        var invoker: String?
        var points: Int
        var triggerId: EntityID
        var payers: [Payer]?
        var endsRun = true

        init(invoker: String?, points: Int, triggerId: EntityID, payers: [Payer]? = nil) {
            self.invoker = invoker
            self.points = points
            self.triggerId = triggerId
            self.payers = payers
        }

        init(_ agent: GroupAgentInfo, people: GroupPeople) {
            let paidByOthers = agent.paidBy?.contains { $0.userId != agent.invokedByUserId } == true
            self.init(invoker: people.name(ofParticipant: agent.invokedBy), points: agent.points, triggerId: agent.triggerId,
                      payers: paidByOthers ? agent.paidBy?.map { Payer(name: $0.participantId.flatMap(people.name(ofParticipant:)), points: $0.points) } : nil)
        }

        var footnote: String {
            if let payers {
                let list = payers.map { payer in
                    let name = payer.name ?? String(localized: "a member")
                    return payer.points == 0 ? String(localized: "\(name) <1 pt") : String(localized: "\(name) \(payer.points) pts")
                }.joined(separator: " · ")
                return invoker.map { String(localized: "\($0) invoked · Used \(list)") } ?? String(localized: "Used \(list)")
            }
            return switch (invoker, points) {
            case let (invoker?, 0): String(localized: "\(invoker) invoked · <1 pt")
            case let (invoker?, points): String(localized: "\(invoker) invoked · \(points) pts")
            case (nil, 0): String(localized: "<1 pt")
            case let (nil, points): String(localized: "\(points) pts")
            }
        }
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

        var isDeleted: Bool {
            if case let .remote(image) = self { return image.isDeleted }
            return false
        }
    }

    var id: EntityID
    var ledgerId: EntityID
    var mine: Bool
    var sender: String
    var avatar: String?
    var showsSender = true
    var timeLabel: String?
    var body: String
    var mentionNames: [String] = []
    var pictures: [Picture] = []
    var location: GroupLocation?
    var senderDeviceId: EntityID?
    var fromThisDevice = false
    var quote: Quote?
    var reactions: [Reaction] = []
    var edited = false
    var recalled = false
    var status = Status.sent
    var queuedAt: Date?
    var isAgent = false
    var invocation: Invocation?
    var card: GroupAgentCard?
    var cardState: GroupCardState?
    var poll: GroupPoll?
    var weather: WeatherNotice?

    static let emoji = ["👍", "❤️", "😂", "😮", "😢", "🙏"]

    static let timeGap: TimeInterval = 15 * 60

    static func timeLabel(_ date: Date, after previous: Date?, calendar: Calendar = .current) -> String? {
        if let previous, calendar.isDate(date, inSameDayAs: previous) {
            return date.timeIntervalSince(previous) >= timeGap ? date.formatted(date: .omitted, time: .shortened) : nil
        }
        return dayFormatter.string(from: date)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    static func invocationRuns(_ rows: [GroupRow]) -> [GroupRow] {
        var rows = rows
        var quotedTriggers: Set<EntityID> = []
        for index in rows.indices {
            guard let trigger = rows[index].invocation?.triggerId else { continue }
            if !quotedTriggers.insert(trigger).inserted { rows[index].quote = nil }
            if index + 1 < rows.endIndex, rows[index + 1].invocation?.triggerId == trigger { rows[index].invocation?.endsRun = false }
        }
        return rows
    }

    static func preview(of message: GroupMessage) -> String {
        if message.isRecalled { return String(localized: "Message recalled") }
        switch message.kind {
        case .location:
            guard case let .point(point)? = message.location, let name = point.name, !name.isEmpty else { return String(localized: "[Location]") }
            return String(localized: "[Location] \(name)")
        case .liveLocation:
            return String(localized: "[Live Location]")
        case .agentCard:
            return message.card?.kind.preview ?? String(localized: "[Card]")
        case .poll:
            return String(localized: "[Poll] \(message.poll?.question ?? message.body)")
        case .weatherCard:
            return WeatherCardText.preview(message.weather)
        case .unsupported:
            return String(localized: "This message needs a newer version of Nyatabi")
        case .text, .image:
            break
        }
        if !message.body.isEmpty { return MarkdownPlain.text(message.body) }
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
        mentionNames = message.mentions.compactMap(people.name(ofParticipant:))
        pictures = message.images.map(Picture.remote)
        location = message.isRecalled ? nil : message.location
        senderDeviceId = message.senderDeviceId
        fromThisDevice = message.senderDeviceId == me.deviceId
        quote = quoted.map { Quote(name: $0.isMine(me) ? String(localized: "You") : people.name(of: $0), text: Self.preview(of: $0)) }
        reactions = Self.emoji.compactMap { emoji in
            guard let who = message.reactions[emoji], !who.isEmpty else { return nil }
            return Reaction(emoji: emoji, count: who.count, mine: people.me.map(who.contains) ?? false)
        }
        edited = message.editedAt != nil
        recalled = message.isRecalled
        isAgent = message.isAgent
        invocation = message.agent.map { Invocation($0, people: people) }
        card = message.card
        cardState = message.cardState
        poll = message.isRecalled ? nil : message.poll
        weather = message.isRecalled ? nil : message.weather
    }

    init(draft: GroupDraft, people: GroupPeople, me: GroupIdentity, directory: URL, quoted: GroupMessage?) {
        id = draft.id
        ledgerId = draft.ledgerId
        mine = true
        sender = draft.senderName
        avatar = people.participants[draft.participantId]?.avatar
        body = draft.body
        mentionNames = draft.mentions.compactMap(people.name(ofParticipant:))
        pictures = draft.images.map { .local($0, directory: directory) }
        location = draft.location
        senderDeviceId = me.deviceId
        fromThisDevice = true
        quote = quoted.map { Quote(name: $0.isMine(me) ? String(localized: "You") : people.name(of: $0), text: Self.preview(of: $0)) }
        status = draft.state == .failed ? .failed(draft.error ?? "FAILED") : .sending
        queuedAt = draft.createdAt
    }
}
