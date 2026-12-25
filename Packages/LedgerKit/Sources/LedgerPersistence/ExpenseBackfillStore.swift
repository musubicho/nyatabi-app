import Foundation
import GRDB
import LedgerDomain

// One row the user filled on a backfill card: which stay, which of its places (nil for none), and the amount typed.
public struct ExpenseBackfillEntry: Hashable, Sendable {
    public var stay: Int
    public var place: Int?
    public var amount: String

    public init(stay: Int, place: Int?, amount: String) {
        self.stay = stay
        self.place = place
        self.amount = amount
    }
}

public struct ExpenseBackfillCard: Hashable, Sendable {
    public var proposal: ExpenseBackfillProposal
    public var state: ProposalState?
    public var ledgerId: EntityID
}

extension LedgerStore {
    public func expenseBackfill(messageId: EntityID) throws -> ExpenseBackfillCard {
        try writer.read { db in try Self.backfillCard(db, messageId) }
    }

    public func observeExpenseBackfill(messageId: EntityID) -> ValueObservation<ValueReducers.Fetch<ExpenseBackfillCard?>> {
        ValueObservation.tracking { db in try? Self.backfillCard(db, messageId) }
    }

    // Each filled row becomes an ordinary spend: I paid, everyone shares, at the stay's start, at the chosen place. All or nothing.
    @discardableResult
    public func acceptExpenseBackfill(messageId: EntityID, ledgerId: EntityID, entries: [ExpenseBackfillEntry]) throws -> ExpenseBackfillCard {
        try syncWrite { db in
            var card = try Self.backfillCard(db, messageId)
            guard card.state == .pending, card.ledgerId == ledgerId, !entries.isEmpty,
                  Set(entries.map(\.stay)).count == entries.count else { throw ProposalError.notPending(.expenseBackfillCard) }
            guard let me = try Self.fetchMyParticipantId(db, ledgerId: ledgerId, actorId: actorId),
                  let ledger = try Ledger.fetchOne(db, key: ledgerId.description) else { throw ExpenseStoreError.notFound(.update) }
            let sharers = try Participant.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil && Column("isGuest") == false)
                .order(Column("createdAt")).fetchAll(db).map(\.id)
            let currency = card.proposal.currency.isEmpty ? ledger.defaultCurrency : card.proposal.currency
            var created: [ExpenseBackfillProposal.Created] = []
            for entry in entries.sorted(by: { $0.stay < $1.stay }) {
                guard card.proposal.stays.indices.contains(entry.stay) else { throw ProposalError.malformed(.expenseBackfillCard) }
                let stay = card.proposal.stays[entry.stay]
                let place = try entry.place.map { index -> ExpenseBackfillProposal.Place in
                    guard stay.places.indices.contains(index) else { throw ProposalError.malformed(.expenseBackfillCard) }
                    return stay.places[index]
                }
                let amount = try ExpenseChangesProposal.minorUnits(AmountInput.raw(entry.amount), currency: currency)
                var draft = QuickExpense.draft(ledgerId: ledgerId, payer: me, participants: sharers, amountMinor: amount, currency: currency,
                                               category: place?.category ?? CategoryPresets.other,
                                               title: place?.name ?? stay.area ?? String(localized: "Spend", bundle: .module), occurredAt: stay.interval.start)
                if let zone = ledger.timeZone { draft.timeZone = zone }
                let candidate = place.map { Candidate(name: $0.name, address: $0.address, latitude: $0.latitude, longitude: $0.longitude,
                                                      providerId: $0.placeId, category: $0.category, provider: "apple") }
                let expense = try insertReceiptExpense(db, draft, receipt: nil, place: candidate)
                let version = try Int64.fetchOne(db, sql: "SELECT version FROM expense WHERE id = ?", arguments: [expense.id.description]) ?? expense.version
                created.append(ExpenseBackfillProposal.Created(stay: entry.stay, expenseId: expense.id, version: version))
            }
            card.proposal.outcome = .init(created: created)
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', payload = ?, updatedAt = ? WHERE id = ?",
                           arguments: [try card.proposal.encoded(), Date(), messageId.description])
            card.state = .accepted
            return card
        }
    }

    // Deletes what the card recorded; a spend edited or deleted since is left alone and reported.
    @discardableResult
    public func undoExpenseBackfill(messageId: EntityID) throws -> ExpenseBackfillCard {
        try syncWrite { db in
            var card = try Self.backfillCard(db, messageId)
            guard card.state == .accepted, var outcome = card.proposal.outcome, !outcome.undone else { throw ProposalError.notPending(.expenseBackfillCard) }
            for item in outcome.created {
                let current = try Expense.fetchOne(db, key: item.expenseId.description)
                guard let current, current.deletedAt == nil, current.version == item.version else {
                    outcome.undoSkipped.append(item.stay)
                    continue
                }
                try Self.softDeleteExpense(db, id: item.expenseId, actorId: actorId)
            }
            outcome.undone = true
            card.proposal.outcome = outcome
            try db.execute(sql: "UPDATE message SET payload = ?, updatedAt = ? WHERE id = ?", arguments: [try card.proposal.encoded(), Date(), messageId.description])
            return card
        }
    }

    static func backfillCard(_ db: Database, _ id: EntityID) throws -> ExpenseBackfillCard {
        guard let message = try Message.fetchOne(db, key: id.description), message.kind == .expenseBackfill, let payload = message.payload,
              let ledgerId = try Conversation.fetchOne(db, key: message.conversationId.description)?.ledgerId else {
            throw ProposalError.notPending(.expenseBackfillCard)
        }
        return ExpenseBackfillCard(proposal: try ExpenseBackfillProposal.decode(payload), state: message.proposalState, ledgerId: ledgerId)
    }
}
