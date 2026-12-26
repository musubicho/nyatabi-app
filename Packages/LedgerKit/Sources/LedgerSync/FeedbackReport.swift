import Foundation

// A problem report from a feedback card, as POST /feedback takes it. clientId is the card's message id: the server stores one per card.
public struct FeedbackReport: Codable, Sendable, Equatable {
    public struct Body: Codable, Sendable, Equatable {
        public var happened: String
        public var expected: String
        public var actual: String
        public init(happened: String, expected: String, actual: String) { self.happened = happened; self.expected = expected; self.actual = actual }
    }

    public struct Card: Codable, Sendable, Equatable {
        public var id: String
        public var kind: String
        public var state: String?
        public var createdAt: String?
        public var payload: String?
        public init(id: String, kind: String, state: String?, createdAt: String?, payload: String?) {
            self.id = id; self.kind = kind; self.state = state; self.createdAt = createdAt; self.payload = payload
        }
    }

    public var clientId: String
    public var title: String
    public var report: Body
    public var cards: [Card]
    public var env: [String: String?]
    public var diagnostics: String?

    public init(clientId: String, title: String, report: Body, cards: [Card], env: [String: String?], diagnostics: String?) {
        self.clientId = clientId; self.title = title; self.report = report; self.cards = cards; self.env = env; self.diagnostics = diagnostics
    }
}

public struct FeedbackReceipt: Decodable, Sendable, Equatable {
    public var id: String
    // false when this card was sent before; the first report stands.
    public var created: Bool
}
