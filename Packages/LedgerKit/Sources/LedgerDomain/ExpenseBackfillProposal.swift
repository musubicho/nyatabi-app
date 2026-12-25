import Foundation

// The payload of a propose_backfill card: footprint stays with no spend yet, built on the device; then what accepting recorded.
public struct ExpenseBackfillProposal: Hashable, Sendable, Codable {
    public struct Place: Hashable, Sendable, Codable {
        public var placeId: String
        public var name: String
        public var address: String?
        public var latitude: Double
        public var longitude: Double
        // A CategoryPresets id, when the Apple Maps kind suggests one.
        public var category: String?
        public var distanceM: Double?
    }

    public struct Stay: Hashable, Sendable, Codable {
        // Milliseconds since 1970, as the device reported them.
        public var start: Double
        public var end: Double
        public var area: String?
        public var places: [Place]

        public var interval: DateInterval {
            DateInterval(start: Date(timeIntervalSince1970: start / 1000), end: Date(timeIntervalSince1970: max(start, end) / 1000))
        }
    }

    public struct Recorded: Hashable, Sendable, Codable {
        public var start: Double
        public var end: Double
        public var merchant: String
        public var amount: String
        public var currency: String
    }

    public struct Created: Hashable, Sendable, Codable {
        public var stay: Int
        public var expenseId: EntityID
        public var version: Int64

        public init(stay: Int, expenseId: EntityID, version: Int64) {
            self.stay = stay
            self.expenseId = expenseId
            self.version = version
        }
    }

    public struct Outcome: Hashable, Sendable, Codable {
        public var created: [Created]
        public var undone = false
        public var undoSkipped: [Int] = []

        public init(created: [Created]) { self.created = created }
    }

    public var currency: String
    public var stays: [Stay]
    public var recorded: [Recorded]
    public var outcome: Outcome?

    public static func decode(_ json: String) throws -> ExpenseBackfillProposal {
        do {
            return try JSONDecoder().decode(ExpenseBackfillProposal.self, from: Data(json.utf8))
        } catch {
            throw ProposalError.malformed(.expenseBackfillJSON)
        }
    }

    public func encoded() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}
