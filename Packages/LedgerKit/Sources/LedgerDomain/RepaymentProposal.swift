import Foundation

public struct RepaymentProposal: Hashable, Sendable, Codable {
    public var from: String
    public var to: String
    public var amount: String
    public var currency: String
    public var note: String?

    public struct Resolved: Hashable, Sendable {
        public var from: EntityID
        public var to: EntityID
        public var amount: Money
        public var note: String?
    }

    public static func decode(_ json: String) throws -> RepaymentProposal {
        do { return try JSONDecoder().decode(RepaymentProposal.self, from: Data(json.utf8)) } catch { throw ProposalError.malformed(.repaymentJSON) }
    }

    public func resolve(participants: [(id: EntityID, name: String)]) throws -> Resolved {
        func member(_ name: String) throws -> EntityID {
            let key = name.trimmingCharacters(in: .whitespaces)
            guard let match = participants.first(where: { $0.name.caseInsensitiveCompare(key) == .orderedSame }) else { throw ProposalError.unknownMember(key) }
            return match.id
        }
        let code = currency.trimmingCharacters(in: .whitespaces).uppercased()
        guard code.count == 3 else { throw ProposalError.invalidCurrency(currency) }
        guard let money = Money(parsing: amount, currency: code) else { throw ProposalError.invalidAmount(amount) }
        let (fromId, toId) = (try member(from), try member(to))
        guard fromId != toId else { throw ProposalError.samePerson }
        return Resolved(from: fromId, to: toId, amount: money, note: note)
    }
}
