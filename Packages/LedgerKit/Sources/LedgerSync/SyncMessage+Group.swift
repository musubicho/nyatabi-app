import Foundation
import LedgerDomain
import LedgerPersistence

public struct GroupCursor: Hashable, Sendable {
    public var cursor: Int64
    public var read: Int64
    public var mutedUntil: Date?

    public init(cursor: Int64, read: Int64, mutedUntil: Date?) {
        self.cursor = cursor
        self.read = read
        self.mutedUntil = mutedUntil
    }
}

extension SyncOutbound {
    static func timestamp(_ date: Date) -> String {
        groupTimestamps().string(from: date)
    }

    var groupFields: [String: Any] {
        switch self {
        case let .groupSend(msgId, draft):
            let message: [String: Any] = [
                "id": draft.id.description, "kind": draft.images.isEmpty ? "text" : "image", "body": draft.body, "mentions": draft.mentions,
                "replyTo": draft.replyTo?.description as Any? ?? NSNull(),
                "images": draft.images.map { ["sha256": $0.sha256, "thumb": $0.thumb, "thumbhash": $0.thumbhash, "width": $0.width, "height": $0.height] },
                "participantId": draft.participantId, "senderName": draft.senderName,
            ]
            return ["msgId": msgId, "ledgerId": draft.ledgerId.description, "message": message]
        case let .groupEdit(msgId, ledgerId, id, body, mentions):
            return ["msgId": msgId, "ledgerId": ledgerId.description, "id": id.description, "body": body, "mentions": mentions]
        case let .groupRecall(msgId, ledgerId, id):
            return ["msgId": msgId, "ledgerId": ledgerId.description, "id": id.description]
        case let .groupReact(msgId, ledgerId, id, emoji, on, participantId):
            return ["msgId": msgId, "ledgerId": ledgerId.description, "id": id.description, "emoji": emoji, "on": on, "participantId": participantId]
        case let .groupRead(ledgerId, ordinal):
            return ["ledgerId": ledgerId.description, "ordinal": ordinal]
        case let .groupMute(ledgerId, until):
            return ["ledgerId": ledgerId.description, "until": until.map(Self.timestamp) as Any? ?? NSNull()]
        case let .groupFetch(ledgerId, after):
            return ["ledgerId": ledgerId.description, "after": after]
        case let .groupHistory(ledgerId, before):
            return ["ledgerId": ledgerId.description, "before": before]
        case let .presence(foreground):
            return ["foreground": foreground]
        default:
            return [:]
        }
    }
}

extension SyncInbound {
    static func group(_ type: String, _ frame: [String: Any], _ malformed: SyncFrameError) throws -> SyncInbound? {
        switch type {
        case "group":
            guard let ledgerId = entityID(frame["ledgerId"]), let prevSeq = int64(frame["prevSeq"]) else { throw malformed }
            return .group(ledgerId: ledgerId, prevSeq: prevSeq, messages: try groupMessages(frame, ledgerId, malformed), hasMore: frame["hasMore"] as? Bool ?? false)
        case "group.reset":
            guard let ledgerId = entityID(frame["ledgerId"]), let lastSeq = int64(frame["lastSeq"]) else { throw malformed }
            return .groupReset(ledgerId: ledgerId, lastSeq: lastSeq, messages: try groupMessages(frame, ledgerId, malformed), more: frame["more"] as? Bool ?? false)
        case "group.page":
            guard let ledgerId = entityID(frame["ledgerId"]) else { throw malformed }
            return .groupPage(ledgerId: ledgerId, messages: try groupMessages(frame, ledgerId, malformed), more: frame["more"] as? Bool ?? false)
        case "group.ack":
            guard let msgId = frame["msgId"] as? String, let id = entityID(frame["id"]), let seq = int64(frame["seq"]), let ordinal = int64(frame["ordinal"]) else { throw malformed }
            return .groupAck(msgId: msgId, id: id, seq: seq, ordinal: ordinal)
        case "group.member":
            guard let ledgerId = entityID(frame["ledgerId"]), let read = int64(frame["readOrdinal"]), let unread = int64(frame["unread"]),
                  let asOf = int64(frame["asOfOrdinal"]) else { throw malformed }
            let muted = (frame["mutedUntil"] as? String).flatMap { groupTimestamps().date(from: $0) }
            return .groupMember(GroupMemberUpdate(ledgerId: ledgerId, readOrdinal: read, mutedUntil: muted, unread: unread, asOfOrdinal: asOf))
        default:
            return nil
        }
    }

    private static func groupMessages(_ frame: [String: Any], _ ledgerId: EntityID, _ malformed: SyncFrameError) throws -> [GroupMessage] {
        try (frame["messages"] as? [[String: Any]] ?? []).map { item in
            guard let id = entityID(item["id"]), let ordinal = int64(item["ordinal"]), let seq = int64(item["seq"]), let device = entityID(item["senderDeviceId"]),
                  let participant = item["senderParticipantId"] as? String, let name = item["senderName"] as? String,
                  let kind = (item["kind"] as? String).flatMap(GroupMessage.Kind.init(rawValue:)), let created = int64(item["createdAt"]) else { throw malformed }
            let images = (item["images"] as? [[String: Any]] ?? []).compactMap { image -> GroupImage? in
                guard let sha = image["sha256"] as? String, let thumb = image["thumb"] as? String, let thumbhash = image["thumbhash"] as? String,
                      let width = (image["width"] as? NSNumber)?.intValue, let height = (image["height"] as? NSNumber)?.intValue else { return nil }
                return GroupImage(sha256: sha, thumb: thumb, thumbhash: thumbhash, width: width, height: height, deleted: image["deleted"] as? Bool)
            }
            return GroupMessage(id: id, ledgerId: ledgerId, ordinal: ordinal, seq: seq, senderUserId: item["senderUserId"] as? String, senderDeviceId: device,
                                senderParticipantId: participant, senderName: name, kind: kind, body: item["body"] as? String ?? "",
                                mentions: item["mentions"] as? [String] ?? [], replyTo: entityID(item["replyTo"]), images: images,
                                reactions: item["reactions"] as? [String: [String]] ?? [:], createdAt: date(created),
                                editedAt: int64(item["editedAt"]).map(date), deletedAt: int64(item["deletedAt"]).map(date))
        }
    }

    private static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
}

func groupTimestamps() -> ISO8601DateFormatter {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
}

extension SyncInbound {
    var groupLedgerId: EntityID? {
        switch self {
        case let .group(ledgerId, _, _, _), let .groupReset(ledgerId, _, _, _), let .groupPage(ledgerId, _, _): ledgerId
        case let .groupMember(update): update.ledgerId
        default: nil
        }
    }
}
