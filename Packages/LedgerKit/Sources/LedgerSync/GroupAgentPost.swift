import Foundation
import LedgerDomain
import LedgerPersistence

// What a run on this phone posts to the group: the harness's reply rows, minus `pollPlaces` rows, which become places added to the poll being enriched.
public struct GroupAgentPost: Sendable {
    public struct PollPlaces: Hashable, Sendable {
        public var pollId: EntityID
        public var placeIds: [String]
    }

    public var ledgerId: EntityID
    public var runId: EntityID
    public var triggerId: EntityID
    // JSON array of text, agentCard and poll rows, as `group.agent.post` takes them.
    public var rows: Data
    public var pollPlaces: PollPlaces?
    public let isEmpty: Bool

    static let maxPollPlaces = 8

    // `reply` is the harness's GroupReplyRow JSON array; `enriching` is the poll an enrich run adds places to (pollPlaces rows of any other run are dropped).
    public init(ledgerId: EntityID, runId: EntityID, triggerId: EntityID, reply: Data, enriching: EntityID?) throws {
        let all = try JSONSerialization.jsonObject(with: reply) as? [[String: Any]] ?? []
        var rows: [[String: Any]] = []
        var placeIds: [String] = []
        for row in all {
            if row["kind"] as? String == "pollPlaces" {
                for id in row["placeIds"] as? [String] ?? [] where !placeIds.contains(id) { placeIds.append(id) }
            } else {
                rows.append(row)
            }
        }
        self.ledgerId = ledgerId
        self.runId = runId
        self.triggerId = triggerId
        self.rows = try JSONSerialization.data(withJSONObject: rows)
        pollPlaces = enriching.flatMap { placeIds.isEmpty ? nil : PollPlaces(pollId: $0, placeIds: Array(placeIds.prefix(Self.maxPollPlaces))) }
        isEmpty = rows.isEmpty && pollPlaces == nil
    }

    var fields: [String: Any] {
        var fields: [String: Any] = ["ledgerId": ledgerId.description, "runId": runId.description, "triggerId": triggerId.description,
                                     "rows": (try? JSONSerialization.jsonObject(with: rows)) ?? []]
        if let pollPlaces { fields["pollPlaces"] = ["pollId": pollPlaces.pollId.description, "placeIds": pollPlaces.placeIds] }
        return fields
    }
}

// The group history a run on this phone reads, in the harness's GroupMessage shape (the one the server's own runs built).
public enum GroupAgentCapsule {
    public static let historyLimit = 50

    // The trigger and up to `limit` earlier messages, recalled ones left out. Throws when the trigger is not among `messages`.
    public static func transcript(_ messages: [GroupMessage], triggerId: EntityID, limit: Int = historyLimit) throws -> [[String: Any]] {
        let kept = messages.filter { $0.deletedAt == nil }
        guard let index = kept.firstIndex(where: { $0.id == triggerId }) else { throw GroupAgentCapsuleError.triggerMissing }
        return kept[max(0, index - limit)...index].map(message)
    }

    static func message(_ message: GroupMessage) -> [String: Any] {
        var fields: [String: Any] = [
            "id": message.id.description, "senderParticipantId": message.senderParticipantId, "senderName": message.senderName,
            "kind": message.kind.rawValue, "body": message.body, "mentions": message.mentions,
            "createdAt": Int64((message.createdAt.timeIntervalSince1970 * 1000).rounded()), "isAgent": message.isAgent,
            "invokedBy": message.agent?.invokedBy as Any? ?? NSNull(),
        ]
        switch message.location {
        case let .point(point)?: fields["location"] = ["name": point.name as Any? ?? NSNull()]
        case .live?: fields["location"] = ["name": NSNull()]
        case nil: break
        }
        if let card = message.card {
            fields["card"] = ["kind": card.kind.rawValue, "state": message.cardState?.rawValue as Any? ?? NSNull(), "payload": card.payload]
        } else if message.kind == .weatherCard, let state = message.cardState {
            fields["card"] = ["kind": "weather", "state": state.rawValue, "payload": NSNull()]
        }
        if let poll = message.poll { fields["poll"] = summary(poll) }
        return fields
    }

    private static func summary(_ poll: GroupPoll) -> [String: Any] {
        let winner = poll.result.flatMap { $0.picked ?? ($0.winners.count == 1 ? $0.winners[0] : nil) }
        let options = poll.options.map { option -> [String: Any] in
            var fields: [String: Any] = ["id": option.id]
            if let text = option.text { fields["text"] = text }
            if let place = option.place { fields["placeId"] = place.placeId }
            if let name = option.point?.name { fields["pointName"] = name }
            return fields
        }
        return ["question": poll.question, "status": poll.status.rawValue, "options": options, "votes": poll.votes, "winner": winner as Any? ?? NSNull()]
    }
}

public enum GroupAgentCapsuleError: Error {
    case triggerMissing
}
