import Foundation
import LedgerDomain
import LedgerPersistence

extension SyncOutbound {
    // localGroupAgent: this app runs Musubi for its own mentions and posts the reply, so the server runs no agent for its messages.
    static let features = ["groupPoll", "weatherCard", "localGroupAgent"]

    var pollFields: [String: Any] {
        switch self {
        case let .groupPollVote(msgId, ledgerId, id, participantId, optionIds, proxy):
            var fields: [String: Any] = ["msgId": msgId, "ledgerId": ledgerId.description, "id": id.description, "participantId": participantId, "optionIds": optionIds]
            if let proxy { fields["as"] = proxy }
            return fields
        case let .groupPollAddOption(msgId, ledgerId, id, participantId, text):
            return ["msgId": msgId, "ledgerId": ledgerId.description, "id": id.description, "participantId": participantId, "option": ["text": text]]
        case let .groupPollRemoveOption(msgId, ledgerId, id, participantId, optionId), let .groupPollPick(msgId, ledgerId, id, participantId, optionId):
            return ["msgId": msgId, "ledgerId": ledgerId.description, "id": id.description, "participantId": participantId, "optionId": optionId]
        default:
            return [:]
        }
    }

    static func pollFields(_ poll: GroupPollDraft) -> [String: Any] {
        let options = poll.options.map { option -> [String: Any] in
            guard let point = option.point else { return ["text": option.text] }
            return ["text": option.text, "point": pointFields(point)]
        }
        return ["question": poll.question, "multi": poll.multi, "closesInMinutes": poll.closesInMinutes, "options": options]
    }
}

extension SyncInbound {
    static func groupPoll(_ value: Any?, _ type: String) throws -> GroupPoll? {
        guard let fields = value as? [String: Any] else {
            guard value == nil || value is NSNull else { throw SyncFrameError(type, .groupPoll) }
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        do {
            return try decoder.decode(GroupPoll.self, from: JSONSerialization.data(withJSONObject: fields))
        } catch {
            throw SyncFrameError(type, .groupPoll)
        }
    }
}
