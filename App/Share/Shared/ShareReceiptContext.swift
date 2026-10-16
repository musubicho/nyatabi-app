import Foundation
import LedgerDomain
import LedgerPersistence

struct ShareReceiptContext: Codable, Sendable {
    var actorId: EntityID
    var ledger: Ledger
    var participants: [Participant]
    var rates: [ExchangeRate]
    var facts: Data
    var plans: [Plan] = []

    static func file(_ id: String) -> URL? {
        ShareInbox.container?.appending(path: "ShareReceiptContexts", directoryHint: .isDirectory).appending(path: id + ".json")
    }

    static func read(_ id: String) throws -> Self {
        guard !LedgerLockPreferences.ids.contains(id), let url = file(id) else { throw ProposalError.ledgerUnavailable(.shareReceiptContext) }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    func confirmation(_ payload: String, at date: Date, rate: ExchangeRate? = nil) throws -> ConfirmedReceipt {
        var confirmed = ConfirmedReceipt(actorId: actorId, ledger: ledger, payload: payload, participants: participants, readAt: date, rate: rate)
        confirmed.planId = try ExpenseProposal.decode(payload).matchPlan(in: plans)?.id
        let draft = try confirmed.draft()
        let ids = Set(participants.map(\.id) + draft.newGuests.map(\.id))
        _ = try ExpenseBuilder.build(draft, ledgerParticipantIds: ids, actorId: actorId)
        return confirmed
    }
}
