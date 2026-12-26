import Foundation
import GRDB
import LedgerDomain

public enum ImportError: Error, Equatable, Sendable, LocalizedError {
    // An entry the ledger cannot take; the whole import is rolled back, so the user can ask for a fixed card.
    case row(Int?, ProposalError)

    public var errorDescription: String? {
        switch self {
        case .row(let row?, _): String(localized: "Row \(row) of the file can't be recorded, so nothing was imported. Ask the assistant to fix that row.", bundle: .module)
        case .row(nil, _): String(localized: "One row of the file can't be recorded, so nothing was imported. Ask the assistant to fix it.", bundle: .module)
        }
    }
}

extension LedgerStore {
    // Writes the whole card in one transaction: the new ledger, every expense and every plan, or nothing. Returns the ledger.
    @discardableResult
    public func acceptImport(messageId: EntityID) throws -> EntityID {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == .importProposal,
                  message.proposalState == .pending, let payload = message.payload,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.description)
            else { throw ProposalError.notPending(.importCard) }
            let proposal = try ImportProposal.decode(payload)
            let now = Date()
            let ledgerId: EntityID
            if let new = proposal.newLedger {
                let (ledger, _) = try Self.insertLedger(db, actorId: actorId, name: new.name, type: new.cover ?? "trip", currency: new.currency,
                                                        settlementCurrency: new.settlementCurrency, note: new.note, startsOn: new.startsOn,
                                                        endsOn: new.endsOn, members: new.members, myName: new.myName, timeZone: new.timeZone)
                ledgerId = ledger.id
                // Like a new-ledger card: the ledger's chat can read back the home chat that made it.
                if conversation.scope == .home {
                    _ = try Self.openConversation(db, scope: .ledger(ledger.id), source: conversation.source, reference: (conversation.id, now))
                }
            } else {
                guard let target = conversation.scope == .home ? message.targetLedgerId : conversation.ledgerId else {
                    throw ProposalError.notPending(.importCard)
                }
                try Self.requireActiveLedger(db, target)
                ledgerId = target
            }
            let ledger = try Ledger.fetchOne(db, key: ledgerId.description)
            let timeZone = ledger?.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current
            for entry in proposal.expenses {
                do {
                    _ = try insertProposalExpense(db, proposal: entry.value, now: now, ledgerId: ledgerId, planId: nil, timeZone: timeZone)
                } catch let error as ProposalError { throw ImportError.row(entry.row, error) }
            }
            for entry in proposal.plans {
                do { try Self.insertPlan(db, entry.value.draft(ledgerId: ledgerId), actorId: actorId) }
                catch let error as ProposalError { throw ImportError.row(entry.row, error) }
            }
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', targetLedgerId = ?, updatedAt = ? WHERE id = ?",
                           arguments: [ledgerId.description, now, messageId.description])
            return ledgerId
        }
    }
}
