import Foundation
import LedgerDomain
import LedgerPersistence

public struct GroupRequestContext: Hashable, Sendable {
    public var locale: String
    public var timeZone: String

    public init(locale: String, timeZone: String) {
        self.locale = locale
        self.timeZone = timeZone
    }

    public static var current: GroupRequestContext {
        GroupRequestContext(locale: Locale.reply.identifier(.bcp47), timeZone: TimeZone.current.identifier)
    }
}

public struct GroupSuggestion: Hashable, Sendable, Identifiable {
    public enum Intent: String, Sendable {
        case expense, plan, nearby, decide, question
    }

    public var id: EntityID
    public var ledgerId: EntityID
    public var intent: Intent
    public var triggerId: EntityID
    public var expiresAt: Date

    public init(id: EntityID, ledgerId: EntityID, intent: Intent, triggerId: EntityID, expiresAt: Date) {
        self.id = id
        self.ledgerId = ledgerId
        self.intent = intent
        self.triggerId = triggerId
        self.expiresAt = expiresAt
    }
}

public struct GroupAgentError: Error, Hashable, Sendable {
    public enum Code: String, Sendable {
        case signInRequired = "AI_SIGN_IN_REQUIRED"
        case cloudRequired = "AI_CLOUD_REQUIRED"
        case quotaExceeded = "AI_QUOTA_EXCEEDED"
        case busy = "AGENT_BUSY"
        case suggestionExpired = "SUGGESTION_EXPIRED"
        case failed = "AGENT_FAILED"
    }

    public var ledgerId: EntityID
    public var triggerId: EntityID?
    public var code: Code

    public init(ledgerId: EntityID, triggerId: EntityID?, code: Code) {
        self.ledgerId = ledgerId
        self.triggerId = triggerId
        self.code = code
    }
}

public enum GroupCardResolution: String, Sendable {
    case accepted, dismissed
}

extension SyncOutbound {
    var agentFields: [String: Any] {
        switch self {
        case let .groupAgentAsk(msgId, ledgerId, suggestionId, context):
            ["msgId": msgId, "ledgerId": ledgerId.description, "suggestionId": suggestionId.description, "locale": context.locale, "timeZone": context.timeZone]
        case let .groupAgentRetry(msgId, ledgerId, triggerId, context):
            ["msgId": msgId, "ledgerId": ledgerId.description, "id": triggerId.description, "locale": context.locale, "timeZone": context.timeZone]
        case let .groupAgentDismiss(ledgerId, suggestionId):
            ["ledgerId": ledgerId.description, "suggestionId": suggestionId.description]
        case let .groupAgentResolve(msgId, ledgerId, id, state):
            ["msgId": msgId, "ledgerId": ledgerId.description, "id": id.description, "state": state.rawValue]
        case let .groupWeatherResolve(msgId, ledgerId, id, participantId, state):
            ["msgId": msgId, "ledgerId": ledgerId.description, "id": id.description, "participantId": participantId, "state": state.rawValue]
        default:
            pollFields
        }
    }
}

extension SyncInbound {
    static func agent(_ type: String, _ frame: [String: Any]) throws -> SyncInbound? {
        switch type {
        case "group.agent.suggest":
            guard let ledgerId = entityID(frame["ledgerId"]), let id = entityID(frame["suggestionId"]),
                  let intent = (frame["intent"] as? String).flatMap(GroupSuggestion.Intent.init(rawValue:)), let triggerId = entityID(frame["triggerId"]),
                  let expiresAt = (frame["expiresAt"] as? NSNumber)?.doubleValue else { throw SyncFrameError(type, .agentSuggest) }
            return .groupAgentSuggest(GroupSuggestion(id: id, ledgerId: ledgerId, intent: intent, triggerId: triggerId,
                                                      expiresAt: Date(timeIntervalSince1970: expiresAt / 1000)))
        case "group.agent.typing":
            guard let ledgerId = entityID(frame["ledgerId"]), let invokedBy = frame["invokedBy"] as? String, let on = frame["on"] as? Bool else { throw SyncFrameError(type, .agentTyping) }
            return .groupAgentTyping(ledgerId: ledgerId, invokedBy: invokedBy, on: on)
        case "group.agent.error":
            guard let ledgerId = entityID(frame["ledgerId"]), let code = (frame["code"] as? String).flatMap(GroupAgentError.Code.init(rawValue:)) else { throw SyncFrameError(type, .agentErrorFields) }
            let triggerId = try nullable(frame["triggerId"], SyncFrameError(type, .agentErrorTrigger)) { entityID($0) }
            return .groupAgentError(GroupAgentError(ledgerId: ledgerId, triggerId: triggerId, code: code))
        default:
            return nil
        }
    }

    static func decodeAgentFields(_ item: [String: Any], into message: inout GroupMessage, _ type: String) throws {
        message.agent = try nullable(item["agent"], SyncFrameError(type, .messageAgent)) { try groupAgent($0, type) }
        message.resolvedBy = try nullable(item["resolvedBy"], SyncFrameError(type, .messageResolvedBy)) { $0 as? String }
        if message.kind == .weatherCard { return decodeWeather(item, into: &message) }
        if message.isAgent, message.agent == nil { throw SyncFrameError(type, .messageAgentMissing) }
        guard message.kind == .agentCard else {
            guard isNull(item["card"]), isNull(item["cardState"]) else { throw SyncFrameError(type, .messageCardUnexpected) }
            return
        }
        guard message.agent != nil, let fields = item["card"] as? [String: Any],
              let kind = (fields["kind"] as? String).flatMap(GroupAgentCard.Kind.init(rawValue:)), let tool = fields["tool"] as? String,
              let payload = fields["payload"] as? String, let state = (item["cardState"] as? String).flatMap(GroupCardState.init(rawValue:)) else { throw SyncFrameError(type, .messageCard) }
        let target = try nullable(fields["targetLedgerId"], SyncFrameError(type, .messageCardTarget)) { entityID($0) }
        message.card = GroupAgentCard(kind: kind, tool: tool, payload: payload, targetLedgerId: target)
        message.cardState = state
    }

    private static func decodeWeather(_ item: [String: Any], into message: inout GroupMessage) {
        message.cardState = (item["cardState"] as? String).flatMap(GroupCardState.init(rawValue:))
        guard var fields = item["card"] as? [String: Any] else { return }
        fields["id"] = fields["noticeId"]
        fields["ledgerId"] = message.ledgerId.description
        message.weather = (try? JSONSerialization.data(withJSONObject: fields)).flatMap { try? JSONDecoder().decode(WeatherNotice.self, from: $0) }
    }

    private static func groupAgent(_ value: Any, _ type: String) throws -> GroupAgentInfo {
        guard let fields = value as? [String: Any], let invokedBy = fields["invokedBy"] as? String, let userId = fields["invokedByUserId"] as? String,
              let points = (fields["points"] as? NSNumber)?.intValue, let triggerId = entityID(fields["triggerId"]) else { throw SyncFrameError(type, .messageAgent) }
        return GroupAgentInfo(invokedBy: invokedBy, invokedByUserId: userId, points: points, triggerId: triggerId)
    }

    private static func isNull(_ value: Any?) -> Bool {
        value == nil || value is NSNull
    }

    private static func nullable<T>(_ value: Any?, _ malformed: SyncFrameError, _ parse: (Any) throws -> T?) throws -> T? {
        guard let value, !(value is NSNull) else { return nil }
        guard let parsed = try parse(value) else { throw malformed }
        return parsed
    }
}
