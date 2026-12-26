import Foundation
import LedgerDomain
import LedgerPersistence

public struct SyncLedgerCursor: Hashable, Sendable {
    public var id: EntityID
    public var cursor: Int64
    public var generation: String?
    public var group: GroupCursor?

    public init(id: EntityID, cursor: Int64, generation: String?, group: GroupCursor? = nil) {
        self.id = id
        self.cursor = cursor
        self.generation = generation
        self.group = group
    }
}

public enum SyncOutbound: Sendable {
    case hello(ledgers: [SyncLedgerCursor], chatCursor: Int64)
    case push(msgId: String, restore: Bool, actions: [SyncAction])
    case register(ledgerId: EntityID, shared: Bool)
    case fetch(ledgerId: EntityID, after: Int64, limit: Int?)
    case chatFetch(after: Int64)
    case chatAck(seq: Int64)
    case agentModel(streamId: String, delta: Bool, messages: Int, text: String)
    case agentCancel(streamId: String)
    case groupSend(msgId: String, draft: GroupDraft, context: GroupRequestContext)
    case groupEdit(msgId: String, ledgerId: EntityID, id: EntityID, body: String, mentions: [String])
    case groupRecall(msgId: String, ledgerId: EntityID, id: EntityID)
    case groupLiveStop(msgId: String, ledgerId: EntityID, id: EntityID)
    case groupAgentAsk(msgId: String, ledgerId: EntityID, suggestionId: EntityID, context: GroupRequestContext)
    case groupAgentRetry(msgId: String, ledgerId: EntityID, triggerId: EntityID, context: GroupRequestContext)
    case groupAgentDismiss(ledgerId: EntityID, suggestionId: EntityID)
    case groupAgentResolve(msgId: String, ledgerId: EntityID, id: EntityID, state: GroupCardResolution)
    case groupWeatherResolve(msgId: String, ledgerId: EntityID, id: EntityID, participantId: String, state: GroupCardResolution)
    case groupReact(msgId: String, ledgerId: EntityID, id: EntityID, emoji: String, on: Bool, participantId: String)
    case groupPollVote(msgId: String, ledgerId: EntityID, id: EntityID, participantId: String, optionIds: [String], as: String?)
    case groupPollAddOption(msgId: String, ledgerId: EntityID, id: EntityID, participantId: String, text: String)
    case groupPollRemoveOption(msgId: String, ledgerId: EntityID, id: EntityID, participantId: String, optionId: String)
    case groupPollPick(msgId: String, ledgerId: EntityID, id: EntityID, participantId: String, optionId: String)
    case groupPollEnrich(msgId: String, ledgerId: EntityID, id: EntityID, participantId: String, context: GroupRequestContext)
    case groupRead(ledgerId: EntityID, ordinal: Int64)
    case groupMute(ledgerId: EntityID, until: Date?)
    case groupFetch(ledgerId: EntityID, after: Int64)
    case groupHistory(ledgerId: EntityID, before: Int64)
    case presence(foreground: Bool)

    public var type: String {
        switch self {
        case .hello: "hello"
        case .push: "push"
        case .register: "register"
        case .fetch: "fetch"
        case .chatFetch: "chat.fetch"
        case .chatAck: "chat.ack"
        case .agentModel: "agent.model"
        case .agentCancel: "agent.cancel"
        case .groupSend: "group.send"
        case .groupEdit: "group.edit"
        case .groupRecall: "group.recall"
        case .groupLiveStop: "group.live.stop"
        case .groupAgentAsk: "group.agent.ask"
        case .groupAgentRetry: "group.agent.retry"
        case .groupAgentDismiss: "group.agent.dismiss"
        case .groupAgentResolve: "group.agent.resolve"
        case .groupWeatherResolve: "group.weather.resolve"
        case .groupReact: "group.react"
        case .groupPollVote: "group.poll.vote"
        case .groupPollAddOption: "group.poll.addOption"
        case .groupPollRemoveOption: "group.poll.removeOption"
        case .groupPollPick: "group.poll.pick"
        case .groupPollEnrich: "group.poll.enrich"
        case .groupRead: "group.read"
        case .groupMute: "group.mute"
        case .groupFetch: "group.fetch"
        case .groupHistory: "group.history"
        case .presence: "presence"
        }
    }

    public func encoded() throws -> String {
        switch self {
        case let .hello(ledgers, chatCursor):
            let items = ledgers.map { ledger in
                var item: [String: Any] = ["id": ledger.id.description, "cursor": ledger.cursor, "generation": ledger.generation as Any? ?? NSNull()]
                if let group = ledger.group {
                    item["groupCursor"] = group.cursor
                    item["groupRead"] = group.read
                    item["groupMutedUntil"] = group.mutedUntil.map(Self.timestamp) as Any? ?? NSNull()
                }
                return item
            }
            return try json(["ledgers": items, "chatCursor": chatCursor, "features": Self.features, "messageKinds": MessageKind.allCases.map(\.rawValue)])
        case let .push(msgId, restore, actions):
            var head: [String: Any] = ["type": type, "msgId": msgId]
            if restore { head["restore"] = true }
            let items = try actions.map { action -> String in
                let fields = ["id": action.id, "ledgerId": action.ledgerId.description, "entity": action.entity.rawValue, "entityId": action.entityId.description]
                let object = String(decoding: try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]), as: UTF8.self)
                return object.dropLast() + #","payload":"# + action.payload + "}"
            }
            let prefix = String(decoding: try JSONSerialization.data(withJSONObject: head, options: [.sortedKeys]), as: UTF8.self)
            return prefix.dropLast() + #","actions":["# + items.joined(separator: ",") + "]}"
        case let .register(ledgerId, shared):
            return try json(["ledgerId": ledgerId.description, "shared": shared])
        case let .fetch(ledgerId, after, limit):
            var fields: [String: Any] = ["ledgerId": ledgerId.description, "after": after]
            if let limit { fields["limit"] = limit }
            return try json(fields)
        case let .chatFetch(after):
            return try json(["after": after])
        case let .chatAck(seq):
            return try json(["seq": seq])
        case let .agentModel(_, _, _, text):
            return text
        case let .agentCancel(streamId):
            return try json(["streamId": streamId])
        default:
            return try json(groupFields)
        }
    }

    func json(_ fields: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: fields.merging(["type": type]) { $1 }, options: [.sortedKeys]), as: UTF8.self)
    }
}

public struct SyncInboundAction: Hashable, Sendable {
    public var id: String
    public var entity: SyncEntity
    public var entityId: EntityID
    public var actorId: EntityID
    public var payload: String
    public var seq: Int64

    public init(id: String, entity: SyncEntity, entityId: EntityID, actorId: EntityID, payload: String, seq: Int64) {
        self.id = id
        self.entity = entity
        self.entityId = entityId
        self.actorId = actorId
        self.payload = payload
        self.seq = seq
    }

    public func action(in ledgerId: EntityID) -> SyncAction {
        SyncAction(id: id, ledgerId: ledgerId, entity: entity, entityId: entityId, payload: payload, actorId: actorId, serverSeq: seq)
    }
}

extension RawSyncAction {
    func known(_ entity: SyncEntity) -> SyncInboundAction {
        SyncInboundAction(id: id, entity: entity, entityId: entityId, actorId: actorId, payload: payload, seq: serverSeq)
    }
}

public struct SyncAccepted: Hashable, Sendable {
    public var id: String
    public var seq: Int64
}

public struct SyncRejected: Hashable, Sendable {
    public var id: String
    public var code: String
}

public struct SyncAckRange: Hashable, Sendable {
    public var ledgerId: EntityID
    public var prevSeq: Int64
    public var through: Int64
}

public struct SyncFrame: Sendable {
    public var ledgerId: EntityID
    public var prevSeq: Int64
    public var through: Int64
    public var actions: [SyncInboundAction]
    public var unknown: [RawSyncAction]
    public var hasMore: Bool
}

public enum SyncLedgerState: String, Sendable {
    case registered, reset, removed, unknown, cloudSyncOff
}

public struct SyncRoleEntry: Hashable, Sendable {
    public var ledgerId: EntityID
    public var role: SyncLedgerRole
}

public struct SyncRefusal: Hashable, Sendable {
    public enum Reason: Hashable, Sendable { case notOwner, ledgerCompleted }

    public var ledgerId: EntityID
    public var reason: Reason
    public var count: Int
}

public enum SyncInbound: Sendable {
    case ready
    case ping
    case actions(SyncFrame)
    case ack(msgId: String, accepted: [SyncAccepted], rejected: [SyncRejected], ranges: [SyncAckRange])
    case ledger(ledgerId: EntityID, state: SyncLedgerState, generation: String?, shared: Bool?, role: SyncLedgerRole?)
    case roles([SyncRoleEntry])
    case ledgerRole(ledgerId: EntityID, role: SyncLedgerRole)
    case chat(events: [ChatIncoming], hasMore: Bool)
    case transfer(ChatTransfer)
    case location(CompanionUpdate)
    case error(code: String, retryAfter: Int?, msgId: String?)
    case agentEvent(streamId: String, event: Data, kind: String)
    case agentError(streamId: String, status: Int, body: Data)
    case group(ledgerId: EntityID, prevSeq: Int64, messages: [GroupMessage], hasMore: Bool)
    case groupReset(ledgerId: EntityID, lastSeq: Int64, messages: [GroupMessage], more: Bool)
    case groupPage(ledgerId: EntityID, messages: [GroupMessage], more: Bool)
    case groupAck(msgId: String, id: EntityID, seq: Int64, ordinal: Int64, changed: Bool = true)
    case groupMember(GroupMemberUpdate)
    case groupAgentSuggest(GroupSuggestion)
    case groupAgentTyping(ledgerId: EntityID, invokedBy: String, on: Bool)
    case groupAgentError(GroupAgentError)
}

struct SyncFrameError: Error, Equatable, CustomNSError {
    // Codes reach exported diagnostics. Append new sites; never renumber.
    enum Site: Int, Sendable {
        case actions = 1, actionItem, ack, ledger, role, chatEvent, transfer, location, agentEvent, agentError, error
        case group, groupReset, groupPage, groupAck, groupMember, groupMessage, groupPoint, groupLive
        case agentSuggest, agentTyping, agentErrorFields, agentErrorTrigger
        case messageAgent, messageResolvedBy, messageAgentMissing, messageCardUnexpected, messageCard, messageCardTarget
        case groupPoll, messageWeather
    }

    var type: String
    var site: Site

    init(_ type: String, _ site: Site) {
        self.type = type
        self.site = site
    }

    static var errorDomain: String { "LedgerSync.SyncFrameError" }
    var errorCode: Int { site.rawValue }
}

extension SyncInbound {
    static func decode(_ text: String) throws -> SyncInbound? {
        guard let frame = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let type = frame["type"] as? String else { return nil }
        switch type {
        case "ready": return .ready
        case "ping": return .ping
        case "actions":
            guard let ledgerId = entityID(frame["ledgerId"]), let items = frame["actions"] as? [[String: Any]],
                  let prevSeq = int64(frame["prevSeq"]), let through = int64(frame["through"]) else { throw SyncFrameError(type, .actions) }
            var known: [SyncInboundAction] = []
            var unknown: [RawSyncAction] = []
            for item in items {
                let action = try inboundAction(item, type)
                if let entity = SyncEntity(rawValue: action.entity) { known.append(action.known(entity)) } else { unknown.append(action) }
            }
            return .actions(SyncFrame(ledgerId: ledgerId, prevSeq: prevSeq, through: through, actions: known, unknown: unknown, hasMore: frame["hasMore"] as? Bool ?? false))
        case "ack":
            guard let msgId = frame["msgId"] as? String else { throw SyncFrameError(type, .ack) }
            let accepted = (frame["accepted"] as? [[String: Any]] ?? []).compactMap { item in
                (item["id"] as? String).flatMap { id in int64(item["seq"]).map { SyncAccepted(id: id, seq: $0) } }
            }
            let rejected = (frame["rejected"] as? [[String: Any]] ?? []).compactMap { item in
                (item["id"] as? String).flatMap { id in (item["code"] as? String).map { SyncRejected(id: id, code: $0) } }
            }
            let ranges = (frame["ledgers"] as? [[String: Any]] ?? []).compactMap { item in
                entityID(item["ledgerId"]).flatMap { ledgerId in
                    int64(item["prevSeq"]).flatMap { prevSeq in int64(item["through"]).map { SyncAckRange(ledgerId: ledgerId, prevSeq: prevSeq, through: $0) } }
                }
            }
            return .ack(msgId: msgId, accepted: accepted, rejected: rejected, ranges: ranges)
        case "ledger":
            guard let ledgerId = entityID(frame["ledgerId"]), let state = (frame["state"] as? String).flatMap(SyncLedgerState.init(rawValue:)) else { throw SyncFrameError(type, .ledger) }
            return .ledger(ledgerId: ledgerId, state: state, generation: frame["generation"] as? String, shared: frame["shared"] as? Bool,
                           role: (frame["role"] as? String).flatMap(SyncLedgerRole.init(rawValue:)))
        case "roles":
            return .roles((frame["ledgers"] as? [[String: Any]] ?? []).compactMap { item in
                entityID(item["ledgerId"]).flatMap { ledgerId in (item["role"] as? String).flatMap(SyncLedgerRole.init(rawValue:)).map { SyncRoleEntry(ledgerId: ledgerId, role: $0) } }
            })
        case "role":
            guard let ledgerId = entityID(frame["ledgerId"]), let role = (frame["role"] as? String).flatMap(SyncLedgerRole.init(rawValue:)) else { throw SyncFrameError(type, .role) }
            return .ledgerRole(ledgerId: ledgerId, role: role)
        case "chat":
            return .chat(events: try (frame["events"] as? [[String: Any]] ?? []).map { try chatEvent($0, type) }, hasMore: frame["hasMore"] as? Bool ?? false)
        case "transfer":
            guard let id = frame["id"] as? String, let deviceId = entityID(frame["deviceId"]) else { throw SyncFrameError(type, .transfer) }
            return .transfer(ChatTransfer(id: id, deviceId: deviceId))
        case "location":
            guard let ledgerId = entityID(frame["ledgerId"]), let deviceId = entityID(frame["deviceId"]) else { throw SyncFrameError(type, .location) }
            let fix = CompanionFix(latitude: frame["latitude"] as? Double, longitude: frame["longitude"] as? Double, accuracy: frame["accuracy"] as? Double,
                                   at: frame["at"] as? String, live: frame["live"] as? Bool)
            return .location(CompanionUpdate(ledgerId: ledgerId, deviceId: deviceId, fix: fix))
        case "agent.event":
            guard let streamId = frame["streamId"] as? String, let event = frame["event"] as? [String: Any], let kind = event["type"] as? String else { throw SyncFrameError(type, .agentEvent) }
            return .agentEvent(streamId: streamId, event: try JSONSerialization.data(withJSONObject: event), kind: kind)
        case "agent.error":
            guard let streamId = frame["streamId"] as? String, let status = (frame["status"] as? NSNumber)?.intValue, let body = frame["body"] else { throw SyncFrameError(type, .agentError) }
            return .agentError(streamId: streamId, status: status, body: try JSONSerialization.data(withJSONObject: body))
        case "error":
            guard let code = frame["code"] as? String else { throw SyncFrameError(type, .error) }
            return .error(code: code, retryAfter: (frame["retryAfter"] as? NSNumber)?.intValue, msgId: frame["msgId"] as? String)
        default:
            return try group(type, frame)
        }
    }

    static func entityID(_ value: Any?) -> EntityID? { (value as? String).flatMap { EntityID($0) } }

    static func int64(_ value: Any?) -> Int64? { (value as? NSNumber)?.int64Value }

    private static func inboundAction(_ item: [String: Any], _ type: String) throws -> RawSyncAction {
        guard let id = item["id"] as? String, let entity = item["entity"] as? String,
              let entityId = entityID(item["entityId"]), let actorId = entityID(item["actorId"]), let seq = int64(item["seq"]),
              let payload = item["payload"], JSONSerialization.isValidJSONObject(payload) else { throw SyncFrameError(type, .actionItem) }
        return RawSyncAction(id: id, entity: entity, entityId: entityId, actorId: actorId,
                             payload: String(decoding: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), as: UTF8.self), serverSeq: seq)
    }

    private static func chatEvent(_ event: [String: Any], _ type: String) throws -> ChatIncoming {
        guard let seq = int64(event["seq"]), let conversation = event["conversation"] as? String,
              let turnId = entityID(event["turnId"]), let deviceId = entityID(event["deviceId"]), let payload = event["payload"] else { throw SyncFrameError(type, .chatEvent) }
        return ChatIncoming(seq: seq, conversation: conversation, turnId: turnId, deviceId: deviceId, payload: try JSONSerialization.data(withJSONObject: payload))
    }
}
