import Foundation

public struct GroupPoll: Hashable, Sendable, Codable {
    public struct Place: Hashable, Sendable, Codable {
        public var provider: String
        public var placeId: String

        public init(provider: String, placeId: String) {
            self.provider = provider
            self.placeId = placeId
        }
    }

    public struct Option: Hashable, Sendable, Codable, Identifiable {
        public var id: String
        public var text: String?
        public var place: Place?
        public var point: GroupPoint?
        public var addedBy: String

        public init(id: String, text: String? = nil, place: Place? = nil, point: GroupPoint? = nil, addedBy: String) {
            self.id = id
            self.text = text
            self.place = place
            self.point = point
            self.addedBy = addedBy
        }
    }

    public struct Result: Hashable, Sendable, Codable {
        public var winners: [String]
        public var picked: String?
        public var pickedBy: String?
        public var random: Bool

        public init(winners: [String], picked: String?, pickedBy: String?, random: Bool) {
            self.winners = winners
            self.picked = picked
            self.pickedBy = pickedBy
            self.random = random
        }
    }

    public enum Status: String, Sendable, Codable {
        case open, closed
    }

    public var question: String
    public var multi: Bool
    public var closesAt: Date
    public var owner: String
    public var options: [Option]
    public var votes: [String: [String]]
    public var proxies: [String: String]
    public var removed: [String]
    public var status: Status
    public var closedAt: Date?
    public var result: Result?
    public var reminded: Bool

    public init(question: String, multi: Bool, closesAt: Date, owner: String, options: [Option], votes: [String: [String]] = [:], proxies: [String: String] = [:],
                removed: [String] = [], status: Status = .open, closedAt: Date? = nil, result: Result? = nil, reminded: Bool = false) {
        self.question = question
        self.multi = multi
        self.closesAt = closesAt
        self.owner = owner
        self.options = options
        self.votes = votes
        self.proxies = proxies
        self.removed = removed
        self.status = status
        self.closedAt = closedAt
        self.result = result
        self.reminded = reminded
    }

    public static let maxOptions = 8

    public func isOpen(at now: Date) -> Bool { status == .open && now < closesAt }

    public func voters(of optionId: String) -> [String] { votes[optionId] ?? [] }

    public func choice(of participantId: String) -> Set<String> {
        Set(votes.compactMap { $0.value.contains(participantId) ? $0.key : nil })
    }

    public var voterCount: Int { Set(votes.values.flatMap(\.self)).count }

    public var isTied: Bool { (result?.winners.count ?? 0) > 1 && result?.picked == nil }

    public var winner: String? {
        guard let result else { return nil }
        return result.picked ?? (result.winners.count == 1 ? result.winners[0] : nil)
    }
}

public struct GroupPollDraft: Hashable, Sendable {
    public struct Option: Hashable, Sendable {
        public var text: String
        public var point: GroupPoint?

        public init(text: String, point: GroupPoint? = nil) {
            self.text = text
            self.point = point
        }
    }

    public var question: String
    public var multi: Bool
    public var closesInMinutes: Int
    public var options: [Option]

    public init(question: String, multi: Bool, closesInMinutes: Int, options: [Option]) {
        self.question = question
        self.multi = multi
        self.closesInMinutes = closesInMinutes
        self.options = options
    }

    public init(question: String, multi: Bool, closesInMinutes: Int, options: [String]) {
        self.init(question: question, multi: multi, closesInMinutes: closesInMinutes, options: options.map { Option(text: $0) })
    }
}
