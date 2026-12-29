import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

// Money the expense-changes card does not cover: a manual exchange rate, as the settlement screen sets it. A confirm card (money).
// Deleting an expense or a repayment, reimbursements, cashback, refunds and moves go through expense.change, the card with its own undo.
extension OperationRegistry {
    static let moneyOperations: [String: Operation] = [
        "ledger.setRate": Operation(layer: .data, run: { args, context in
            let ledger = try context.ledger()
            guard let currency = args["currency"] as? String, let text = args["rate"] as? String,
                  let rate = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), rate > 0 else {
                throw OperationError.invalid("The rate needs a currency and a positive number.")
            }
            try context.store.setRates(ledgerId: ledger.id, [currency: rate], source: .manual)
            return OperationOutcome(summary: "Set 1 \(currency) = \(text) \(ledger.settlementCurrency)",
                                    line: String(localized: "1 \(currency) = \(text) \(ledger.settlementCurrency)"))
        }),
    ]
}
