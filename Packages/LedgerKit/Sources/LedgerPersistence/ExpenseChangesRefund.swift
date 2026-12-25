import Foundation
import GRDB
import LedgerDomain

// A refund on a bill several people paid; the card cannot tell whose payment it lowers.
struct RefundNeedsOnePayer: Error {}

extension ExpenseChangeMath {
    // The stored bill plus one negative line: on a named item it follows that item's sharers and weights, otherwise every share in proportion.
    static func refundedDraft(_ db: Database, expense: Expense, change: ExpenseChangesProposal.Change, now: Date = Date()) throws -> ExpenseDraft {
        var draft = try LedgerStore.storedDraft(db, expense)
        let amount = try ExpenseChangesProposal.minorUnits(change.amount ?? "", currency: expense.currency)
        let paying = draft.payments.indices.filter { draft.payments[$0].amountMinor > 0 }
        guard paying.count == 1, let payer = paying.first else { throw RefundNeedsOnePayer() }
        // The whole bill back leaves nothing paid: that is a delete, not a refund.
        guard amount < draft.payments[payer].amountMinor, amount < draft.totalMinor else { throw ProposalError.invalidAmount(change.amount ?? "") }
        let day = try refundDay(change.refundedOn, timeZone: TimeZone(identifier: expense.timeZone) ?? .current, now: now)
        if let name = change.item {
            let key = normalized(name)
            guard let item = draft.lines.first(where: { $0.kind == .item && normalized($0.name) == key }), amount <= item.amountMinor else {
                throw ProposalError.invalidAmount(name)
            }
            let consumers = item.consumers.map { ConsumerDraft($0.participantId, weight: item.splitRule == .exact ? $0.exactMinor ?? 0 : $0.weight) }
            draft.lines.append(LineDraft(kind: .discount, name: String(localized: "Refund · \(item.name)", bundle: .module), amountMinor: -amount,
                                         consumers: consumers, refundedAt: day))
        } else {
            // Weighted by what each person owes now, so earlier refunds, discounts and service lines keep their effect.
            let consumers = try currentShares(db, expenseId: expense.id).map { ConsumerDraft($0.key, weight: $0.value) }
            draft.lines.append(LineDraft(kind: .discount, name: String(localized: "Refund", bundle: .module), amountMinor: -amount,
                                         splitRule: consumers.isEmpty ? .proportional : .weighted, consumers: consumers, refundedAt: day))
        }
        draft.payments[payer].amountMinor -= amount
        if let tax = draft.includedTaxMinor, tax > draft.totalMinor { draft.includedTaxMinor = draft.totalMinor }
        return draft
    }

    private static func currentShares(_ db: Database, expenseId: EntityID) throws -> [EntityID: Int64] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT je.participantId, -SUM(je.amountMinor) AS owed
            FROM journalEntry je JOIN journalTx t ON t.id = je.txId
            WHERE t.sourceType = 'expense' AND t.sourceId = ? AND je.lineId IS NOT NULL
            GROUP BY je.participantId ORDER BY je.participantId
            """, arguments: [expenseId.description])
        return Dictionary(uniqueKeysWithValues: rows.compactMap { row -> (EntityID, Int64)? in
            let owed: Int64 = row["owed"]
            let id: EntityID = row["participantId"]
            return owed > 0 ? (id, owed) : nil
        })
    }

    private static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    // Noon of that local day, so the date reads the same wherever the bill is shown; no day means now.
    private static func refundDay(_ text: String?, timeZone: TimeZone, now: Date) throws -> Date {
        guard let text else { return now }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let day = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) else {
            throw ProposalError.malformed(.expenseChangesCard)
        }
        return day
    }
}
