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

    // A footprint stay heading the places found near it.
    struct Stay: Decodable, Equatable {
        let start: Double
        let end: Double
        let area: String?
        let refs: [Int]

        var interval: DateInterval {
            DateInterval(start: Date(timeIntervalSince1970: start / 1000), end: Date(timeIntervalSince1970: max(start, end) / 1000))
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
    let stays: [Stay]
    let dates: [String]
    let people: [Person]
    let preselected: [String]
    let answer: Chosen?

    private enum CodingKeys: String, CodingKey { case scene, question, center, places, stays, dates, people, preselected, answer }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scene = try container.decode(ChoiceAnswer.Scene.self, forKey: .scene)
        question = try container.decode(String.self, forKey: .question)
        center = try container.decodeIfPresent(Coordinate.self, forKey: .center)
        places = try container.decodeIfPresent([Place].self, forKey: .places) ?? []
        stays = try container.decodeIfPresent([Stay].self, forKey: .stays) ?? []
        dates = try container.decodeIfPresent([String].self, forKey: .dates) ?? []
        people = try container.decodeIfPresent([Person].self, forKey: .people) ?? []
        preselected = try container.decodeIfPresent([String].self, forKey: .preselected) ?? []
        answer = try container.decodeIfPresent(Chosen.self, forKey: .answer)
    }

    enum Phase: Equatable {
        case pending(ChoiceCard)
        case answered(ChoiceCard, Chosen)
        case dismissed(String)
    }

    static func phase(_ message: Message) -> Phase? {
        guard let card = decode(message.payload) else { return nil }
        switch message.proposalState {
        case .accepted: return card.answer.map { .answered(card, $0) } ?? .dismissed(card.question)
        case .dismissed: return .dismissed(card.question)
        default: return .pending(card)
        }
    }

    // A footprint card opens on the likeliest place of the newest stay; a nearby card on the closest place.
    var nearestRef: Int? { stays.first?.refs.first ?? places.min { ($0.distanceM ?? .infinity) < ($1.distanceM ?? .infinity) }?.ref }

    func hiddenCount(answered chosen: Chosen) -> Int {
        places.count - (places.contains { chosen.values.contains($0.placeId) } ? 1 : 0)
    }

    func answer(messageId: EntityID, place: Place) throws -> ChoiceAnswer {
        try ChoiceAnswer(messageId: messageId, scene: .place, values: [place.placeId], label: place.name, place: place.candidate,
                         stay: stays.first { $0.refs.contains(place.ref) }?.interval, ref: place.ref)
    }

    // A map pick on a footprint card still means where the user was, somewhere in the stays shown.
    private var staysSpan: DateInterval? {
        guard let first = stays.map(\.start).min(), let last = stays.map(\.end).max() else { return nil }
        return DateInterval(start: Date(timeIntervalSince1970: first / 1000), end: Date(timeIntervalSince1970: max(first, last) / 1000))
    }

    // A place picked on the full map instead of the card; a dropped pin has no provider id, so its coordinate stands in.
    func answer(messageId: EntityID, picked: Candidate) throws -> ChoiceAnswer {
        try ChoiceAnswer(messageId: messageId, scene: .place, values: [picked.providerId ?? "\(picked.latitude),\(picked.longitude)"],
                         label: picked.name, place: picked, stay: staysSpan)
    }

    struct Day: Equatable {
        let date: String
        let top: String?
        let isToday: Bool
    }

    // Labels above each date block: today by name, then the trip day, then yesterday or tomorrow outside a trip.
    static func days(_ dates: [String], startsOn: String?, endsOn: String?, today: String) -> [Day] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let start = LocalClock.day(today).flatMap { calendar.date(from: $0) }
        return dates.map { date in
            let day = LocalClock.day(date).flatMap { calendar.date(from: $0) }
            let offset: Int? = if let start, let day { calendar.dateComponents([.day], from: start, to: day).day } else { nil }
            let trip = day.flatMap { TripDay(startsOn: startsOn, endsOn: endsOn, on: $0, calendar: calendar) }
            let top: String? = if offset == 0 {
                String(localized: "Today")
            } else if let trip {
                TripDayText.day(trip.index)
            } else {
                switch offset {
                case -1: String(localized: "Yesterday")
                case 1: String(localized: "Tomorrow")
                default: nil
                }
            }
            return Day(date: date, top: top, isToday: offset == 0)
        }
    }

    func answer(messageId: EntityID, date: String) throws -> ChoiceAnswer {
        try ChoiceAnswer(messageId: messageId, scene: .date, values: [date], label: DayFormat.monthDay(date) ?? date)
    }

    func answer(messageId: EntityID, people chosen: Set<String>) throws -> ChoiceAnswer {
        let picked = people.filter { chosen.contains($0.id) }
        return try ChoiceAnswer(messageId: messageId, scene: .people, values: picked.map(\.id), label: picked.map(\.name).formatted(.list(type: .and)))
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
