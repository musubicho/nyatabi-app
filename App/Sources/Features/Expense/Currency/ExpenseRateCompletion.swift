import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor
enum ExpenseRateCompletion {
    /// Finish the rate before committing the entry, so totals never briefly omit it.
    static func ensure(currency: String, ledgerId: EntityID, from presenter: UIViewController, store: LedgerStore = AppServices.store) async throws -> Bool {
        let currency = currency.trimmingCharacters(in: .whitespaces).uppercased()
        guard currency.count == 3 else { throw ProposalError.invalidCurrency(currency) }
        let settlement = try await store.writer.read { db in
            guard let ledger = try Ledger.fetchOne(db, key: ledgerId.description) else { throw ProposalError.ledgerUnavailable }
            return ledger.settlementCurrency
        }
        let existing = try await store.writer.read { try LedgerStore.fetchRates($0, ledgerId: ledgerId) }
        guard currency != settlement, !existing.contains(where: { $0.currency == currency && $0.rate > 0 }) else { return true }

        let result: ExchangeRateFetcher.Result?
        do { result = try await ExchangeRateFetcher.fetch(settlement: settlement, currencies: [currency]) }
        catch is CancellationError { throw CancellationError() }
        catch { result = nil }
        try Task.checkCancellation()
        let rate: Decimal
        let source: RateSource
        if let fetched = result?.rates[currency], fetched > 0 {
            rate = fetched
            source = .fetched
        } else {
            guard presenter.viewIfLoaded?.window != nil,
                  let manual = await ask(currency: currency, settlement: settlement, from: presenter) else { return false }
            rate = manual
            source = .manual
        }
        try await store.syncWrite { db in
            guard let ledger = try Ledger.fetchOne(db, key: ledgerId.description), ledger.settlementCurrency == settlement else {
                throw RateError.settlementChanged
            }
            // Preserve a rate entered elsewhere while the request or alert was pending.
            guard !(try LedgerStore.fetchRates(db, ledgerId: ledgerId)).contains(where: { $0.currency == currency && $0.rate > 0 }) else { return }
            try ExchangeRate(ledgerId: ledgerId, currency: currency, rate: rate, source: source,
                             asOf: source == .fetched ? result?.asOf : nil, updatedAt: Date()).upsert(db)
            try SyncLog.touch(db, .ledger, ledgerId)
        }
        return true
    }

    private static func ask(currency: String, settlement: String, from presenter: UIViewController) async -> Decimal? {
        await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: String(localized: "Add the \(currency) exchange rate"), message: String(localized: "It can't be fetched right now. Enter how much \(settlement) equals 1 \(currency) to continue."), preferredStyle: .alert)
            alert.addTextField {
                $0.placeholder = "1 \(currency) = ? \(settlement)"
                $0.keyboardType = .decimalPad
            }
            alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in continuation.resume(returning: nil) })
            let save = UIAlertAction(title: String(localized: "Continue"), style: .default) { [weak alert] _ in
                continuation.resume(returning: ExchangeRateFetcher.manualRate(alert?.textFields?.first?.text ?? ""))
            }
            save.isEnabled = false
            alert.textFields?.first?.addAction(UIAction { [weak alert, weak save] _ in
                save?.isEnabled = ExchangeRateFetcher.manualRate(alert?.textFields?.first?.text ?? "") != nil
            }, for: .editingChanged)
            alert.addAction(save)
            presenter.present(alert, animated: true)
        }
    }

    private enum RateError: LocalizedError {
        case settlementChanged
        var errorDescription: String? { String(localized: "The settlement currency changed. Please confirm this expense again.") }
    }
}
