import Foundation
import LedgerDomain
import LedgerPersistence

// The payload of a choice message: what an ask_* tool offered, plus the pick once the user answered.
struct ChoiceCard: Decodable, Equatable {
    struct Coordinate: Decodable, Equatable {
        let latitude: Double
        let longitude: Double
    }

    struct Place: Decodable, Equatable {
        let ref: Int
        let placeId: String
        let name: String
        let address: String?
        let latitude: Double
        let longitude: Double
        let distanceM: Double?

        var candidate: Candidate {
            Candidate(name: name, address: address, latitude: latitude, longitude: longitude, providerId: placeId, provider: "apple")
        }
    }

    struct Person: Decodable, Equatable {
        let id: String
        let name: String
    }

    struct Chosen: Decodable, Equatable {
        let values: [String]
        let label: String
        let place: Candidate?
    }

    let scene: ChoiceAnswer.Scene
    let question: String
    let center: Coordinate?
    let places: [Place]
    let dates: [String]
    let people: [Person]
    let preselected: [String]
    let answer: Chosen?

    private enum CodingKeys: String, CodingKey { case scene, question, center, places, dates, people, preselected, answer }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scene = try container.decode(ChoiceAnswer.Scene.self, forKey: .scene)
        question = try container.decode(String.self, forKey: .question)
        center = try container.decodeIfPresent(Coordinate.self, forKey: .center)
        places = try container.decodeIfPresent([Place].self, forKey: .places) ?? []
        dates = try container.decodeIfPresent([String].self, forKey: .dates) ?? []
        people = try container.decodeIfPresent([Person].self, forKey: .people) ?? []
        preselected = try container.decodeIfPresent([String].self, forKey: .preselected) ?? []
        answer = try container.decodeIfPresent(Chosen.self, forKey: .answer)
    }

    static func decode(_ payload: String?) -> ChoiceCard? {
        payload.flatMap { try? JSONDecoder().decode(Self.self, from: Data($0.utf8)) }
    }

    // A place card replaces the nearby list its options came from, so the chat shows the same places once.
    static func hiddenNearby(_ list: [Message]) -> Set<EntityID> {
        let asking = Set(list.filter { $0.kind == .choice && ChoiceCard.decode($0.payload)?.scene == .place }.compactMap(\.agentRunId))
        return Set(list.filter { $0.kind == .nearbyResult && $0.agentRunId.map(asking.contains) == true }.map(\.id))
    }
}

extension Message {
    // The places a user bubble shows: attached ones, then the place picked on a card.
    var bubblePlaces: [Candidate] { places + [answer?.place].compactMap { $0 } }
}
