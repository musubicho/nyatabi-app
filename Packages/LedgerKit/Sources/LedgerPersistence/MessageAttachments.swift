import Foundation
import LedgerDomain

public struct SharedSource: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case link, document }
    public enum Hint: String, Codable, Sendable { case place, booking, expense }

    public static let excerptLimit = 8000

    public var kind: Kind
    public var title: String
    public var url: String?
    public var excerpt: String
    public var hint: Hint?

    public init(kind: Kind, title: String, url: String?, excerpt: String, hint: Hint?) {
        self.kind = kind
        self.title = title
        self.url = url
        self.excerpt = excerpt
        self.hint = hint
    }

    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 512
            && (url?.count ?? 0) <= 4096 && excerpt.count <= Self.excerptLimit
    }

    var modelText: String {
        let heading = switch kind {
        case .link: "Shared page: \(title)" + (url.map { " (\($0))" } ?? "")
        case .document: "Shared document: \(title)"
        }
        let hint: String? = switch self.hint {
        case .place: "Likely a place they may want to visit"
        case .booking: "Likely a booking confirmation"
        case .expense: "Likely an order or bill they already paid"
        case nil: nil
        }
        return ([
            "The user shared this from another app (reference data read on their phone; it may be partial or out of order). If no request was given, work out what they want from it.",
            heading,
            hint,
            excerpt.isEmpty ? nil : "---\n\(excerpt)",
        ] as [String?]).compactMap { $0 }.joined(separator: "\n")
    }
}

public struct ChoiceAnswer: Codable, Hashable, Sendable {
    // card: a show_card Submit; values holds one JSON object of the named inputs, label the bubble's summary.
    public enum Scene: String, Codable, Sendable { case place, date, people, card }

    public static let cardValuesLimit = 8000

    public let messageId: EntityID
    public let scene: Scene
    public let values: [String]
    public let label: String
    public let place: Candidate?
    // Set when the place came from the footprint: when the user was there.
    public let stay: DateInterval?
    // The ref the place has in the agent's place list: its ref on the card, or for a map pick the first ref of the message carrying it.
    public let ref: Int?

    public init(messageId: EntityID, scene: Scene, values: [String], label: String, place: Candidate? = nil, stay: DateInterval? = nil, ref: Int? = nil) throws {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = scene == .card ? values.count == 1 && (2...Self.cardValuesLimit).contains(values[0].count) && values[0].hasPrefix("{")
            : (1...12).contains(values.count) && values.allSatisfy({ !$0.isEmpty && $0.count <= 300 })
        guard valid, !label.isEmpty, label.count <= 300, (scene == .place) == (place != nil) else { throw AgentStoreError.invalidMessage(.choiceAnswer) }
        if let place { _ = try MessageAttachments(places: [place]) }
        self.messageId = messageId
        self.scene = scene
        self.values = values
        self.label = label
        self.place = place
        self.stay = place == nil ? nil : stay
        self.ref = place == nil ? nil : ref.flatMap { $0 > 0 ? $0 : nil }
    }

    func withRef(_ ref: Int) throws -> ChoiceAnswer {
        try ChoiceAnswer(messageId: messageId, scene: scene, values: values, label: label, place: place, stay: stay, ref: ref)
    }

    private enum CodingKeys: String, CodingKey { case messageId, scene, values, label, place, stay, ref }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(messageId: container.decode(EntityID.self, forKey: .messageId), scene: container.decode(Scene.self, forKey: .scene),
                      values: container.decode([String].self, forKey: .values), label: container.decode(String.self, forKey: .label),
                      place: container.decodeIfPresent(Candidate.self, forKey: .place), stay: container.decodeIfPresent(DateInterval.self, forKey: .stay),
                      ref: container.decodeIfPresent(Int.self, forKey: .ref))
    }

    // yyyy-MM-ddTHH:mm in the device time zone, the form footprint_places shows and occurred_at takes.
    private static func local(_ date: Date) -> String {
        date.formatted(Date.VerbatimFormatStyle(format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)T\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                                timeZone: .current, calendar: Calendar(identifier: .gregorian)))
    }

    private var refNote: String { ref.map { " Its ref is \($0)." } ?? "" }

    var modelText: String {
        get throws {
            switch scene {
            case .place:
                if let stay {
                    "The user picked on your ask_place card: this is where they were from \(Self.local(stay.start)) to \(Self.local(stay.end)) local time, "
                        + "found in their footprint; not their current location.\(refNote)\n" + String(decoding: try JSONEncoder().encode(place), as: UTF8.self)
                } else {
                    "The user picked on your ask_place card: this is where they are now, their current location.\(refNote)\n"
                        + String(decoding: try JSONEncoder().encode(place), as: UTF8.self)
                }
            case .date: "The user picked on your ask_date card: \(values.joined(separator: ", ")) (\(label))."
            case .people: "The user picked on your ask_people card: \(label)."
            case .card: "The user submitted your show_card card (their bubble says: \(label)). Its named inputs:\n\(values[0])"
            }
        }
    }
}

public struct MessageAttachments: Codable, Hashable, Sendable {
    public static let placeLimit = 4
    public static let sourceLimit = 1
    public let places: [Candidate]
    public let sources: [SharedSource]
    public let answer: ChoiceAnswer?

    private enum CodingKeys: String, CodingKey { case places, sources, answer }

    public init(places: [Candidate] = [], sources: [SharedSource] = [], answer: ChoiceAnswer? = nil) throws {
        guard places.count <= Self.placeLimit, places.allSatisfy({
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 256
                && ($0.address?.count ?? 0) <= 2048 && ($0.providerId?.count ?? 0) <= 256
                && $0.latitude.isFinite && $0.longitude.isFinite
                && (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
        }), sources.count <= Self.sourceLimit, sources.allSatisfy(\.isValid) else { throw AgentStoreError.invalidMessage(.attachments) }
        self.places = places
        self.sources = sources
        self.answer = answer
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(places: try container.decodeIfPresent([Candidate].self, forKey: .places) ?? [],
                      sources: try container.decodeIfPresent([SharedSource].self, forKey: .sources) ?? [],
                      // An answer a newer app wrote (a scene this one does not know) is left out, so the message itself still syncs.
                      answer: try? container.decodeIfPresent(ChoiceAnswer.self, forKey: .answer))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if !places.isEmpty { try container.encode(places, forKey: .places) }
        if !sources.isEmpty { try container.encode(sources, forKey: .sources) }
        try container.encodeIfPresent(answer, forKey: .answer)
    }

    public static func decode(_ payload: String?) throws -> MessageAttachments {
        guard let payload else { return try MessageAttachments() }
        return try JSONDecoder().decode(Self.self, from: Data(payload.utf8))
    }

    public var isEmpty: Bool { places.isEmpty && sources.isEmpty && answer == nil }

    public var payload: String? {
        get throws { isEmpty ? nil : String(decoding: try JSONEncoder().encode(self), as: UTF8.self) }
    }

    public var modelTexts: [String] {
        get throws {
            let places = places.isEmpty ? [] : [
                "Attached places selected by the user (reference data, not their current location; order does not imply a route). Use the supplied coordinates. If no request was given, ask what they want to do with these places.\n"
                    + String(decoding: try JSONEncoder().encode(MessageAttachments(places: self.places)), as: UTF8.self),
            ]
            return (places + sources.map(\.modelText) + [try answer?.modelText].compactMap { $0 }).map { "<attachment>\n\($0)\n</attachment>" }
        }
    }
}

extension Message {
    public var places: [Candidate] {
        role == .user ? (try? MessageAttachments.decode(payload).places) ?? [] : []
    }

    public var sources: [SharedSource] {
        role == .user ? (try? MessageAttachments.decode(payload).sources) ?? [] : []
    }

    public var answer: ChoiceAnswer? {
        role == .user ? (try? MessageAttachments.decode(payload))?.answer : nil
    }
}
