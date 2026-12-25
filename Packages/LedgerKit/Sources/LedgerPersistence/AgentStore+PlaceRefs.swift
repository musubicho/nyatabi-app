import Foundation
import GRDB
import LedgerDomain

// Refs the agent can attach a place by are unique in a conversation (the harness numbers them): places on cards count up from
// 1 across the conversation, and places only the model sees take user message n's range from n × placeRefSpan + 1.
extension LedgerStore {
    static let placeRefSpan = 1000
    // Cards whose places a later message can still attach by ref.
    static let earlierPlaceCards = 5

    static func placeRefBase(_ db: Database, conversationId: EntityID, before user: Message?) throws -> Int {
        let count = if let user {
            try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM message WHERE conversationId = ? AND role = 'user' AND (createdAt < ? OR (createdAt = ? AND id <= ?))
                """, arguments: [conversationId.description, user.createdAt, user.createdAt, user.id.description]) ?? 0
        } else {
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM message WHERE conversationId = ? AND role = 'user'", arguments: [conversationId.description]).map { $0 + 1 } ?? 1
        }
        return count * placeRefSpan
    }

    // A place picked on the full map is not on the card, so it takes the first ref of the message that carries it.
    static func numberedAnswer(_ db: Database, conversationId: EntityID, _ answer: ChoiceAnswer?) throws -> ChoiceAnswer? {
        guard let answer, answer.scene == .place, answer.ref == nil else { return answer }
        return try answer.withRef(placeRefBase(db, conversationId: conversationId, before: nil) + 1)
    }

    // For the turn request: this message's ref base, and the places on the latest nearby-result and ask_place cards before it
    // with the refs they were shown with. Google places carry only their id and the search centre.
    public func placeRefs(runId: EntityID) throws -> Data {
        try writer.read { db in
            guard let userId = try EntityID.fetchOne(db, sql: "SELECT userMessageId FROM agentRun WHERE id = ?", arguments: [runId.description]),
                  let user = try Message.fetchOne(db, key: userId.description) else { throw AgentStoreError.invalidMessage(.messageId) }
            let base = try Self.placeRefBase(db, conversationId: user.conversationId, before: user)
            let cards = try Message.filter(Column("conversationId") == user.conversationId.description && Column("createdAt") < user.createdAt)
                .filter([MessageKind.nearbyResult.rawValue, MessageKind.choice.rawValue].contains(Column("kind")))
                .order(Column("createdAt").desc).limit(Self.earlierPlaceCards).fetchAll(db)
            var earlier = cards.flatMap { Self.cardPlaces($0.payload) }
            // Card refs count up across the conversation, so the numbers a user reads on a card are the ones the model cites.
            let shown = try String.fetchAll(db, sql: "SELECT payload FROM message WHERE conversationId = ? AND kind IN (?, ?) AND createdAt < ? AND payload IS NOT NULL",
                                            arguments: [user.conversationId.description, MessageKind.nearbyResult.rawValue, MessageKind.choice.rawValue, user.createdAt])
            let card = shown.flatMap(Self.cardRefs).filter { $0 < Self.placeRefSpan }.max().map { $0 + 1 } ?? 1
            if let place = try MessageAttachments.decode(user.payload).answer?.place, let ref = try MessageAttachments.decode(user.payload).answer?.ref,
               !earlier.contains(where: { $0["ref"] as? Int == ref }) {
                earlier.append(Self.applePlace(ref: ref, placeId: place.providerId, name: place.name, address: place.address,
                                               latitude: place.latitude, longitude: place.longitude))
            }
            return try JSONSerialization.data(withJSONObject: ["base": base, "card": card, "earlier": earlier], options: [.sortedKeys])
        }
    }

    private static func applePlace(ref: Int, placeId: String?, name: String, address: String?, latitude: Double, longitude: Double) -> [String: Any] {
        var place: [String: Any] = ["ref": ref, "provider": "apple", "name": name, "latitude": latitude, "longitude": longitude]
        if let placeId { place["placeId"] = placeId }
        if let address { place["address"] = address }
        return place
    }

    static func cardRefs(_ payload: String?) -> [Int] {
        guard let data = payload?.data(using: .utf8), let card = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let places = card["places"] as? [[String: Any]] else { return [] }
        return places.compactMap { $0["ref"] as? Int }
    }

    static func cardPlaces(_ payload: String?) -> [[String: Any]] {
        guard let data = payload?.data(using: .utf8), let card = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let places = card["places"] as? [[String: Any]] else { return [] }
        let eligible = (card["eligible"] as? [Int]).map(Set.init)
        let center = card["center"] as? [String: Any]
        let google = card["backend"] as? String != nil && card["backend"] as? String != "mapkit"
        if card["scene"] as? String != nil, card["scene"] as? String != "place" { return [] }
        return places.compactMap { place in
            guard let ref = place["ref"] as? Int, eligible?.contains(ref) ?? true else { return nil }
            if google {
                guard let placeId = place["placeId"] as? String, let latitude = center?["latitude"] as? Double,
                      let longitude = center?["longitude"] as? Double else { return nil }
                return ["ref": ref, "provider": "google", "placeId": placeId, "near": ["latitude": latitude, "longitude": longitude]]
            }
            guard let name = place["name"] as? String, let latitude = place["latitude"] as? Double, let longitude = place["longitude"] as? Double else { return nil }
            return applePlace(ref: ref, placeId: place["placeId"] as? String, name: name, address: place["address"] as? String, latitude: latitude, longitude: longitude)
        }
    }
}
