import Foundation

// The payload of a propose_expense_changes card: the model's changes, plus what accepting and undoing did.
public struct ExpenseChangesProposal: Hashable, Sendable, Codable {
    public enum Op: String, Hashable, Sendable, Codable {
        case update, delete, reimburse, unreimburse, cashback
        case deleteTransfer = "delete_transfer"
    }

    public struct Change: Hashable, Sendable, Codable {
        public var op: Op
        public var expenseId: String?
        public var transferId: String?
        public var version: String
        public var expense: ExpenseProposal?
        public var amount: String?
        public var currency: String?

        enum CodingKeys: String, CodingKey {
            case op, version, expense, amount, currency
            case expenseId = "expense_id"
            case transferId = "transfer_id"
        }
    }

    public enum Problem: String, Hashable, Sendable, Codable {
        // detail: the bill has split detail (weights, service lines, items) the resent bill would drop.
        case changed, invalid, detail
    }

    public enum UndoStep: Hashable, Sendable, Codable {
        case expense(index: Int, expenseId: EntityID, before: ExpenseDraft, afterVersion: Int64)
        case deleted(index: Int, expenseId: EntityID, afterVersion: Int64)
        case reimbursement(index: Int, expenseId: EntityID, participantId: EntityID, before: Int64, after: Int64)
        case cashback(index: Int, expenseId: EntityID, participantId: EntityID, before: Money?, afterVersion: Int64)
        case transfer(index: Int, transferId: EntityID, afterVersion: Int64)

        public var index: Int {
            switch self {
            case .expense(let index, _, _, _), .deleted(let index, _, _), .reimbursement(let index, _, _, _, _),
                 .cashback(let index, _, _, _, _), .transfer(let index, _, _): index
            }
        }
    }

    public struct Outcome: Hashable, Sendable, Codable {
        public var applied: [Int] = []
        public var skipped: [Int: Problem] = [:]
        public var undo: [UndoStep] = []
        public var undone = false
        public var undoSkipped: [Int] = []

        public init() {}
    }

    public var changes: [Change]
    public var outcome: Outcome?

    public static func decode(_ json: String) throws -> ExpenseChangesProposal {
        do {
            return try JSONDecoder().decode(ExpenseChangesProposal.self, from: Data(json.utf8))
        } catch {
            throw ProposalError.malformed(.expenseChangesJSON)
        }
    }

    public func encoded() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    public static func minorUnits(_ text: String, currency: String) throws -> Int64 {
        guard let money = Money(parsing: text.trimmingCharacters(in: .whitespaces), currency: currency), money.minor > 0 else { throw ProposalError.invalidAmount(text) }
        return money.minor
    }
}
