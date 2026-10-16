import Foundation
import GRDB
import LedgerDomain

// Freeze the people, date and currency the user reviewed; later imports must not reinterpret their confirmation.
public struct ConfirmedReceipt: Codable, Sendable {
    public var id: EntityID
    public var actorId: EntityID
    public var ledgerId: EntityID
    public var payload: String
    public var participants: [Participant]
    public var readAt: Date
    public var timeZone: String
    public var settlement: String
    public var rate: ExchangeRate?
    public var planId: EntityID?

    public init(actorId: EntityID, ledger: Ledger, payload: String, participants: [Participant], readAt: Date, rate: ExchangeRate?) {
        id = EntityID()
        self.actorId = actorId
        ledgerId = ledger.id
        self.payload = payload
        self.participants = participants
        self.readAt = readAt
        timeZone = TimeZone.current.identifier
        settlement = ledger.settlementCurrency
        self.rate = rate
    }

    public func draft() throws -> ExpenseDraft {
        guard let zone = TimeZone(identifier: timeZone), participants.allSatisfy({ $0.ledgerId == ledgerId }) else { throw ProposalError.malformed(.confirmedReceipt) }
        var draft = try ExpenseProposal.decode(payload).draft(ledgerId: ledgerId, participants: participants, now: readAt, timeZone: zone)
        draft.planId = planId
        return draft
    }
}

extension LedgerStore {
    @discardableResult
    public func importConfirmedReceipt(_ confirmed: ConfirmedReceipt, pages: [ReceiptPage]) throws -> EntityID {
        guard confirmed.actorId == actorId, (1...ReceiptPage.limit).contains(pages.count),
              pages.allSatisfy({ !$0.original.isEmpty && !$0.image.isEmpty }) else { throw AgentStoreError.invalidMessage(.confirmedReceiptPages) }
        return try withFiles {
            let variants = pages.map { ImageVariants.make(original: $0.image) }
            do {
                return try syncWrite { db in
                    if let receipt = try Receipt.fetchOne(db, key: confirmed.id.description) {
                        guard receipt.ledgerId == confirmed.ledgerId, let expenseId = receipt.expenseId else { throw ProposalError.notPending(.receiptConflict) }
                        return expenseId
                    }
                    try Self.requireActiveLedger(db, confirmed.ledgerId)
                    guard let ledger = try Ledger.fetchOne(db, key: confirmed.ledgerId.description), ledger.settlementCurrency == confirmed.settlement else {
                        throw ProposalError.ledgerUnavailable(.receiptLedger)
                    }
                    let draft = try confirmed.draft()
                    if draft.currency != ledger.settlementCurrency,
                       try !Self.fetchRates(db, ledgerId: ledger.id).contains(where: { $0.currency == draft.currency && $0.rate > 0 }) {
                        guard let rate = confirmed.rate, rate.ledgerId == ledger.id, rate.base == ledger.settlementCurrency,
                              rate.currency == draft.currency, !rate.rate.isNaN, rate.rate > 0 else { throw ProposalError.invalidCurrency(draft.currency) }
                        try Self.saveRate(db, ledgerId: ledger.id, currency: rate.currency, rate: rate.rate, source: rate.source, asOf: rate.asOf, now: Date())
                    }
                    let receipt = Receipt(id: confirmed.id, ledgerId: ledger.id, createdAt: confirmed.readAt, thumbhash: variants.first??.thumbhash)
                    try receipt.insert(db)
                    for (index, page) in pages.enumerated() {
                        try ReceiptPage.insert(db, blobs, receiptId: receipt.id, page: index + 1, image: page.image, original: page.original, thumbnail: variants[index]?.thumbnail)
                    }
                    return try insertReceiptExpense(db, draft, receipt: receipt, hint: ExpenseProposal.decode(confirmed.payload).place).id
                }
            } catch {
                try? removeUnreferencedBlobs(pages.flatMap { [BlobStore.hash($0.original), BlobStore.hash($0.image)] }
                    + variants.compactMap { $0.map { BlobStore.hash($0.thumbnail) } })
                throw error
            }
        }
    }
}
