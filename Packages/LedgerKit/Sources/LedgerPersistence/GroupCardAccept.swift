import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    @discardableResult
    public func acceptGroupExpense(_ message: GroupMessage, timeZone: TimeZone = .current, place: Candidate? = nil,
                                   plan: ProposalPlanChoice? = nil) throws -> Expense {
        let payload = try Self.pendingPayload(message, .proposal)
        return try syncWrite { db in
            try insertAcceptedExpense(db, payload: payload, createdAt: message.createdAt, ledgerId: message.ledgerId, timeZone: timeZone,
                                      place: place, plan: plan)
        }
    }

    public func acceptGroupRepayment(_ message: GroupMessage) throws {
        let payload = try Self.pendingPayload(message, .repayment)
        try syncWrite { db in try insertAcceptedRepayment(db, payload: payload, createdAt: message.createdAt, ledgerId: message.ledgerId) }
    }

    public func acceptGroupPlans(_ message: GroupMessage, selected: [Int]) throws -> [Plan] {
        let payload = try Self.pendingPayload(message, .planProposal)
        return try syncWrite { db in try insertAcceptedPlans(db, payload: payload, ledgerId: message.ledgerId, selected: selected) }
    }

    public func acceptGroupPlanChanges(_ message: GroupMessage, selected: [Int]) throws -> [PlanRelocation] {
        let payload = try Self.pendingPayload(message, .planChanges)
        return try syncWrite { db in try applyPlanChanges(db, payload: payload, ledgerId: message.ledgerId, selected: selected) }
    }

    public func acceptGroupBooking(_ message: GroupMessage, timeZone: TimeZone = .current) throws -> (plan: Plan, expense: Expense?) {
        let payload = try Self.pendingPayload(message, .booking)
        return try syncWrite { db in try applyBooking(db, payload: payload, createdAt: message.createdAt, ledgerId: message.ledgerId, timeZone: timeZone) }
    }

    static func pendingPayload(_ message: GroupMessage, _ kind: GroupAgentCard.Kind) throws -> String {
        guard message.kind == .agentCard, message.cardState == .pending, !message.isRecalled, let card = message.card, card.kind == kind,
              card.targetLedgerId.map({ $0 == message.ledgerId }) ?? true else { throw ProposalError.notPending }
        return card.payload
    }
}
