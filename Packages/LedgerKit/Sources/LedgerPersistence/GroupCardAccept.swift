import Foundation
import GRDB
import LedgerDomain

public enum GroupCardError: Error, Equatable, Sendable {
    case notInvoker
}

struct CardIDs {
    let card: EntityID?

    static let fresh = CardIDs(card: nil)

    func id(_ slot: Int) -> EntityID {
        card.map { EntityID.derived(from: $0, slot: slot) } ?? EntityID()
    }

    func guests(in draft: ExpenseDraft) -> ExpenseDraft {
        guard card != nil, !draft.newGuests.isEmpty else { return draft }
        let renamed = Dictionary(uniqueKeysWithValues: draft.newGuests.enumerated().map { ($1.id, id(0x1000 + $0)) })
        var draft = draft
        draft.newGuests = draft.newGuests.map { GuestDraft(id: renamed[$0.id] ?? $0.id, name: $0.name) }
        for index in draft.payments.indices {
            draft.payments[index].participantId = renamed[draft.payments[index].participantId] ?? draft.payments[index].participantId
        }
        for line in draft.lines.indices {
            for consumer in draft.lines[line].consumers.indices {
                let participant = draft.lines[line].consumers[consumer].participantId
                draft.lines[line].consumers[consumer].participantId = renamed[participant] ?? participant
            }
        }
        return draft
    }
}

extension LedgerStore {
    @discardableResult
    public func acceptGroupExpense(_ message: GroupMessage, userId: String, timeZone: TimeZone = .current, place: Candidate? = nil,
                                   plan: ProposalPlanChoice? = nil) throws -> Expense {
        let payload = try Self.pendingPayload(message, .proposal, userId: userId)
        return try acceptingCard(message) { db, ids in
            try insertAcceptedExpense(db, payload: payload, createdAt: message.createdAt, ledgerId: message.ledgerId, timeZone: timeZone,
                                      place: place, plan: plan, ids: ids)
        }
    }

    public func acceptGroupRepayment(_ message: GroupMessage, userId: String) throws {
        let payload = try Self.pendingPayload(message, .repayment, userId: userId)
        try acceptingCard(message) { db, ids in
            try insertAcceptedRepayment(db, payload: payload, createdAt: message.createdAt, ledgerId: message.ledgerId, ids: ids)
        }
    }

    public func acceptGroupPlans(_ message: GroupMessage, userId: String, selected: [Int]) throws -> [Plan] {
        let payload = try Self.pendingPayload(message, .planProposal, userId: userId)
        return try acceptingCard(message) { db, ids in
            try insertAcceptedPlans(db, payload: payload, ledgerId: message.ledgerId, selected: selected, ids: ids)
        }
    }

    public func acceptGroupPlanChanges(_ message: GroupMessage, userId: String, selected: [Int]) throws -> [PlanRelocation] {
        let payload = try Self.pendingPayload(message, .planChanges, userId: userId)
        return try acceptingCard(message) { db, _ in try applyPlanChanges(db, payload: payload, ledgerId: message.ledgerId, selected: selected) }
    }

    public func acceptGroupBooking(_ message: GroupMessage, userId: String, timeZone: TimeZone = .current) throws -> (plan: Plan, expense: Expense?) {
        let payload = try Self.pendingPayload(message, .booking, userId: userId)
        return try acceptingCard(message) { db, ids in
            try applyBooking(db, payload: payload, createdAt: message.createdAt, ledgerId: message.ledgerId, timeZone: timeZone, ids: ids)
        }
    }

    public func hasAcceptedGroupCard(id: EntityID) throws -> Bool {
        try writer.read { try Self.cardAccepted($0, id) }
    }

    private func acceptingCard<T>(_ message: GroupMessage, _ body: (Database, CardIDs) throws -> T) throws -> T {
        try syncWrite { db in
            guard try !Self.cardAccepted(db, message.id) else { throw ProposalError.notPending }
            try db.execute(sql: "INSERT INTO groupCardAccept (cardId, ledgerId, acceptedAt) VALUES (?, ?, ?)",
                           arguments: [message.id.rawValue, message.ledgerId.rawValue, Int64(Date().timeIntervalSince1970 * 1000)])
            return try body(db, CardIDs(card: message.id))
        }
    }

    private static func cardAccepted(_ db: Database, _ id: EntityID) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM groupCardAccept WHERE cardId = ?)", arguments: [id.rawValue]) ?? false
    }

    static func pendingPayload(_ message: GroupMessage, _ kind: GroupAgentCard.Kind, userId: String) throws -> String {
        guard message.kind == .agentCard, message.cardState == .pending, !message.isRecalled, let card = message.card, card.kind == kind,
              card.targetLedgerId.map({ $0 == message.ledgerId }) ?? true else { throw ProposalError.notPending }
        guard message.agent?.invokedByUserId == userId else { throw GroupCardError.notInvoker }
        return card.payload
    }
}
