import Foundation
import LedgerDomain

public struct GroupIdentity: Hashable, Sendable {
    public var deviceId: EntityID
    public var userId: String?

    public init(deviceId: EntityID, userId: String?) {
        self.deviceId = deviceId
        self.userId = userId
    }
}

public struct GroupImage: Hashable, Sendable, Codable {
    public var sha256: String
    public var thumb: String
    public var thumbhash: String
    public var width: Int
    public var height: Int
    public var deleted: Bool?

    public init(sha256: String, thumb: String, thumbhash: String, width: Int, height: Int, deleted: Bool? = nil) {
        self.sha256 = sha256
        self.thumb = thumb
        self.thumbhash = thumbhash
        self.width = width
        self.height = height
        self.deleted = deleted
    }

    public var isDeleted: Bool { deleted == true }
}

public struct GroupPoint: Hashable, Sendable, Codable {
    public var lat: Double
    public var lng: Double
    public var accuracy: Double?
    public var name: String?
    public var address: String?
    public var providerId: String?
    public var provider: String?

    public init(lat: Double, lng: Double, accuracy: Double? = nil, name: String? = nil, address: String? = nil, providerId: String? = nil, provider: String? = nil) {
        self.lat = lat
        self.lng = lng
        self.accuracy = accuracy
        self.name = name
        self.address = address
        self.providerId = providerId
        self.provider = provider
    }
}

public struct GroupLive: Hashable, Sendable, Codable {
    public var startedAt: Date
    public var expiresAt: Date
    public var stoppedAt: Date?

    public init(startedAt: Date, expiresAt: Date, stoppedAt: Date? = nil) {
        self.startedAt = startedAt
        self.expiresAt = expiresAt
        self.stoppedAt = stoppedAt
    }
}

public enum GroupLocation: Hashable, Sendable, Codable {
    case point(GroupPoint)
    case live(GroupLive)
}

public struct GroupAgentInfo: Hashable, Sendable, Codable {
    public var invokedBy: String
    public var invokedByUserId: String
    public var points: Int
    public var triggerId: EntityID
    public var paidBy: [GroupAgentPayment]?

    public init(invokedBy: String, invokedByUserId: String, points: Int, triggerId: EntityID, paidBy: [GroupAgentPayment]? = nil) {
        self.invokedBy = invokedBy
        self.invokedByUserId = invokedByUserId
        self.points = points
        self.triggerId = triggerId
        self.paidBy = paidBy
    }
}

public struct GroupAgentPayment: Hashable, Sendable, Codable {
    public var userId: String
    public var participantId: String?
    public var points: Int

    public init(userId: String, participantId: String?, points: Int) {
        self.userId = userId
        self.participantId = participantId
        self.points = points
    }
}

public struct GroupAgentCard: Hashable, Sendable, Codable {
    public enum Kind: String, Sendable, Codable {
        case proposal, repayment, planProposal, planChanges, booking

        public var messageKind: MessageKind {
            switch self {
            case .proposal: .proposal
            case .repayment: .repayment
            case .planProposal: .planProposal
            case .planChanges: .planChanges
            case .booking: .booking
            }
        }
    }

    public var kind: Kind
    public var tool: String
    public var payload: String
    public var targetLedgerId: EntityID?

    public init(kind: Kind, tool: String, payload: String, targetLedgerId: EntityID? = nil) {
        self.kind = kind
        self.tool = tool
        self.payload = payload
        self.targetLedgerId = targetLedgerId
    }
}

public enum GroupCardState: String, Sendable, Codable {
    case pending, accepted, dismissed
}

public struct GroupMessage: Hashable, Sendable, Identifiable {
    public enum Kind: String, Sendable, Codable {
        case text, image, location, liveLocation, agentCard, poll, weatherCard, unsupported
    }

    public static let agentParticipantId = "agent"
    public static let everyoneMention = "all"

    public var id: EntityID
    public var ledgerId: EntityID
    public var ordinal: Int64
    public var seq: Int64
    public var senderUserId: String?
    public var senderDeviceId: EntityID
    public var senderParticipantId: String
    public var senderName: String
    public var kind: Kind
    public var body: String
    public var mentions: [String]
    public var replyTo: EntityID?
    public var images: [GroupImage]
    public var location: GroupLocation?
    public var reactions: [String: [String]]
    public var createdAt: Date
    public var editedAt: Date?
    public var deletedAt: Date?
    public var agent: GroupAgentInfo?
    public var card: GroupAgentCard?
    public var cardState: GroupCardState?
    public var resolvedBy: String?
    public var poll: GroupPoll?
    public var weather: WeatherNotice?

    public init(id: EntityID, ledgerId: EntityID, ordinal: Int64, seq: Int64, senderUserId: String?, senderDeviceId: EntityID, senderParticipantId: String,
                senderName: String, kind: Kind, body: String, mentions: [String], replyTo: EntityID?, images: [GroupImage], reactions: [String: [String]],
                createdAt: Date, editedAt: Date?, deletedAt: Date?, location: GroupLocation? = nil, agent: GroupAgentInfo? = nil, card: GroupAgentCard? = nil,
                cardState: GroupCardState? = nil, resolvedBy: String? = nil, poll: GroupPoll? = nil, weather: WeatherNotice? = nil) {
        self.poll = poll
        self.weather = weather
        self.agent = agent
        self.card = card
        self.cardState = cardState
        self.resolvedBy = resolvedBy
        self.id = id
        self.ledgerId = ledgerId
        self.ordinal = ordinal
        self.seq = seq
        self.senderUserId = senderUserId
        self.senderDeviceId = senderDeviceId
        self.senderParticipantId = senderParticipantId
        self.senderName = senderName
        self.kind = kind
        self.body = body
        self.mentions = mentions
        self.replyTo = replyTo
        self.images = images
        self.location = location
        self.reactions = reactions
        self.createdAt = createdAt
        self.editedAt = editedAt
        self.deletedAt = deletedAt
    }

    public var isRecalled: Bool { deletedAt != nil }

    public var isAgent: Bool { senderParticipantId == Self.agentParticipantId }

    public func isActiveLive(at now: Date) -> Bool {
        guard kind == .liveLocation, deletedAt == nil, case let .live(live)? = location else { return false }
        return live.stoppedAt == nil && now < live.expiresAt
    }

    public func isMine(_ me: GroupIdentity) -> Bool {
        senderDeviceId == me.deviceId || (senderUserId != nil && senderUserId == me.userId)
    }
}

public struct GroupState: Hashable, Sendable {
    public var ledgerId: EntityID
    public var cursor: Int64
    public var readOrdinal: Int64
    public var unreadBase: Int64
    public var unreadAsOf: Int64
    public var mutedUntil: Date?
    public var historyComplete: Bool

    public init(ledgerId: EntityID, cursor: Int64 = 0, readOrdinal: Int64 = 0, unreadBase: Int64 = 0, unreadAsOf: Int64 = 0, mutedUntil: Date? = nil, historyComplete: Bool = false) {
        self.ledgerId = ledgerId
        self.cursor = cursor
        self.readOrdinal = readOrdinal
        self.unreadBase = unreadBase
        self.unreadAsOf = unreadAsOf
        self.mutedUntil = mutedUntil
        self.historyComplete = historyComplete
    }

    public func isMuted(at now: Date = Date()) -> Bool { mutedUntil.map { $0 > now } ?? false }
}

public struct GroupMemberUpdate: Hashable, Sendable {
    public var ledgerId: EntityID
    public var readOrdinal: Int64
    public var mutedUntil: Date?
    public var unread: Int64
    public var asOfOrdinal: Int64

    public init(ledgerId: EntityID, readOrdinal: Int64, mutedUntil: Date?, unread: Int64, asOfOrdinal: Int64) {
        self.ledgerId = ledgerId
        self.readOrdinal = readOrdinal
        self.mutedUntil = mutedUntil
        self.unread = unread
        self.asOfOrdinal = asOfOrdinal
    }
}

public struct GroupDraftImage: Hashable, Sendable, Codable {
    public var sha256: String
    public var thumb: String
    public var thumbhash: String
    public var width: Int
    public var height: Int
    public var file: String
    public var thumbFile: String

    public init(sha256: String, thumb: String, thumbhash: String, width: Int, height: Int, file: String, thumbFile: String) {
        self.sha256 = sha256
        self.thumb = thumb
        self.thumbhash = thumbhash
        self.width = width
        self.height = height
        self.file = file
        self.thumbFile = thumbFile
    }
}

public struct GroupDraft: Hashable, Sendable, Identifiable {
    public enum State: String, Sendable {
        case queued, uploading, sending, failed
    }

    public var id: EntityID
    public var ledgerId: EntityID
    public var kind: GroupMessage.Kind
    public var body: String
    public var mentions: [String]
    public var replyTo: EntityID?
    public var images: [GroupDraftImage]
    public var location: GroupLocation?
    public var poll: GroupPollDraft?
    public var participantId: String
    public var senderName: String
    public var createdAt: Date
    public var state: State
    public var error: String?

    public init(id: EntityID, ledgerId: EntityID, body: String, mentions: [String], replyTo: EntityID?, images: [GroupDraftImage], participantId: String,
                senderName: String, createdAt: Date, state: State = .queued, error: String? = nil, kind: GroupMessage.Kind = .text, location: GroupLocation? = nil,
                poll: GroupPollDraft? = nil) {
        self.poll = poll
        self.id = id
        self.ledgerId = ledgerId
        self.kind = kind
        self.location = location
        self.body = body
        self.mentions = mentions
        self.replyTo = replyTo
        self.images = images
        self.participantId = participantId
        self.senderName = senderName
        self.createdAt = createdAt
        self.state = state
        self.error = error
    }
}

public enum GroupApply: Hashable, Sendable {
    case applied(inserted: [GroupMessage])
    case gap
}
