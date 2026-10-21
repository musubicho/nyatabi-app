import Foundation
import GRDB
import LedgerDomain

public enum GroupCardError: Error, Equatable, Sendable {
    case notInvoker
    case alreadyAccepted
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
        let slots = Array((try? PlanProposal.decode(payload).plans.indices) ?? 0..<0)
        return try acceptingCard(message, slots: slots) { db, ids in
            try insertAcceptedPlans(db, payload: payload, ledgerId: message.ledgerId, selected: selected, ids: ids)
        }
    }

    public func acceptGroupPlanChanges(_ message: GroupMessage, userId: String, selected: [Int]) throws -> [PlanRelocation] {
        let payload = try Self.pendingPayload(message, .planChanges, userId: userId)
        return try acceptingCard(message, slots: Array(0..<8)) { db, ids in
            try applyPlanChanges(db, payload: payload, ledgerId: message.ledgerId, selected: selected, ids: ids)
        }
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

    private func acceptingCard<T>(_ message: GroupMessage, slots: [Int] = [0, 1], _ body: (Database, CardIDs) throws -> T) throws -> T {
        let ids = CardIDs(card: message.id)
        let derived = slots.map(ids.id)
        do {
            return try syncWrite { db in
                guard try !Self.cardAccepted(db, message.id) else { throw ProposalError.notPending(.groupCardAccepted) }
                guard try !Self.anyRowExists(db, ids: derived) else { throw GroupCardError.alreadyAccepted }
                try Self.markAccepted(db, message)
                return try body(db, ids)
            }
        } catch GroupCardError.alreadyAccepted {
            try writer.write { try Self.markAccepted($0, message) }
            throw GroupCardError.alreadyAccepted
        } catch let error as DatabaseError where error.extendedResultCode == .SQLITE_CONSTRAINT_PRIMARYKEY {
            guard try writer.read({ try Self.anyRowExists($0, ids: derived) }) else { throw error }
            try writer.write { try Self.markAccepted($0, message) }
            throw GroupCardError.alreadyAccepted
        }
    }

    private static func markAccepted(_ db: Database, _ message: GroupMessage) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO groupCardAccept (cardId, ledgerId, acceptedAt) VALUES (?, ?, ?)",
                       arguments: [message.id.rawValue, message.ledgerId.rawValue, Int64(Date().timeIntervalSince1970 * 1000)])
    }

    private static func anyRowExists(_ db: Database, ids: [EntityID]) throws -> Bool {
        let values = ids.map(\.rawValue)
        guard !values.isEmpty else { return false }
        let marks = Array(repeating: "?", count: values.count).joined(separator: ", ")
        let names = ["expense", "transfer", "plan", "planAlternative"]
        let tables = names.map { "SELECT 1 FROM \($0) WHERE id IN (\(marks))" }.joined(separator: " UNION ALL ")
        return try Bool.fetchOne(db, sql: "SELECT EXISTS (\(tables))", arguments: StatementArguments(Array(repeating: values, count: names.count).flatMap { $0 })) ?? false
    }

    private static func cardAccepted(_ db: Database, _ id: EntityID) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM groupCardAccept WHERE cardId = ?)", arguments: [id.rawValue]) ?? false
    }

    static func pendingPayload(_ message: GroupMessage, _ kind: GroupAgentCard.Kind, userId: String) throws -> String {
        guard message.kind == .agentCard, message.cardState == .pending, !message.isRecalled, let card = message.card, card.kind == kind,
              card.targetLedgerId.map({ $0 == message.ledgerId }) ?? true else { throw ProposalError.notPending(.groupCardNotPending) }
        guard message.agent?.invokedByUserId == userId else { throw GroupCardError.notInvoker }
        return card.payload
    }
}
