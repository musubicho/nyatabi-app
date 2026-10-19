import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

private struct ExpenseFormHost: View {
    var scan: ExpenseFormScan?
    var base: ExpenseDraft
    var form: (ExpenseDraft) -> ExpenseFormView

    var body: some View {
        form(scan?.draft ?? base).id(scan?.revision ?? 0)
    }
}

protocol ExpenseFormRoot: View {
    var base: ExpenseDraft { get }
}

extension ExpenseFormView: ExpenseFormRoot {}
extension ExpenseFormHost: ExpenseFormRoot {}

final class ExpenseFormViewController<Root: ExpenseFormRoot>: UIHostingController<Root>, LedgerProtectedScreen {
    var protectedLedgerIds: Set<EntityID> { [rootView.base.ledgerId] }
}

enum ExpenseForm {
    @MainActor
    static func present(from presenter: UIViewController, ledger: Ledger, expenseId: EntityID? = nil, plan: Plan? = nil, draft: ExpenseDraft? = nil,
                        onSaved: @escaping (_ previous: EditableExpense?) -> Void = { _ in }, save: ((ExpenseDraft) async throws -> Void)? = nil,
                        sampleScan: (pages: [ReceiptPage], fill: ExpenseFormScan.Fill)? = nil) {
        if LedgerAccess.shared.isLocked(ledger.id) {
            presenter.withLedgerAccess(ledger.id) {
                present(from: presenter, ledger: ledger, expenseId: expenseId, plan: plan, draft: draft, onSaved: onSaved, save: save, sampleScan: sampleScan)
            }
            return
        }
        let store = AppServices.store
        do {
            guard try !store.writer.read({ try LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) }) else { throw SyncWriteError.ledgerReadOnly }
            let participants = try store.participants(ledgerId: ledger.id)
            guard !participants.isEmpty else { return }
            let editable = try expenseId.map { try store.editableExpense(id: $0) }
            let inUse = try store.writer.read { try LedgerStore.fetchCurrenciesInUse($0, ledgerId: ledger.id) }
            let planStart = plan.flatMap { $0.draft.startInstant(defaultTimeZone: ledger.timeZone ?? TimeZone.current.identifier) }
            let base = editable?.draft ?? draft ?? ExpenseDraft(
                ledgerId: ledger.id, merchant: plan?.title ?? "", occurredAt: planStart ?? .now, timeZone: plan.map { $0.timeZone ?? ledger.timeZone ?? TimeZone.current.identifier } ?? TimeZone.current.identifier,
                currency: ledger.defaultCurrency, lines: [],
                payments: [PaymentDraft(myParticipantId(ledger) ?? participants[0].id, amountMinor: 0)], planId: plan?.id
            )
            let plans = try store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }
            let currencies = Set(CurrencyPresets.common + inUse + [ledger.defaultCurrency, ledger.settlementCurrency, base.currency]).sorted()
            var controller: UIViewController?
            let rates = Dictionary(try store.writer.read { try LedgerStore.fetchRates($0, ledgerId: ledger.id) }.map { ($0.currency, $0.rate) }, uniquingKeysWith: { $1 })
            let scan = editable == nil && draft == nil && save == nil && AISource.isEnabled
                ? ExpenseFormScan(ledger: ledger, draft: base, plans: plans, fill: sampleScan?.fill ?? ReceiptReader.fill) : nil
            let form = ExpenseFormHost(scan: scan, base: base) { base in
                ExpenseFormView(participants: participants, currencies: Set(currencies + [base.currency]).sorted(), base: base, ledgerName: ledger.name,
                                settlementCurrency: ledger.settlementCurrency, rates: rates, plans: !ledger.isTrip ? [] : plans,
                                planTimeZone: ledger.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current, isEditing: editable != nil, scan: scan) {
                    scan?.cancel()
                    controller?.dismiss(animated: true)
                } onSave: { draft in
                    guard try await !store.writer.read({ try LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) }) else { throw SyncWriteError.ledgerReadOnly }
                    guard let controller, try await ExpenseRateCompletion.ensure(currency: draft.currency, ledgerId: ledger.id, from: controller) else { return }
                    if let save {
                        try await save(draft)
                    } else if let expenseId, let editable {
                        try store.updateExpense(id: expenseId, draft, expectedVersion: editable.version)
                    } else {
                        if try scan?.save(draft) != true {
                            try store.createExpense(draft)
                        }
                        SiriTip.recordManualExpense()
                    }
                    controller.dismiss(animated: true)
                    onSaved(editable)
                }
            }
            let formController = ExpenseFormViewController(rootView: form)
            controller = formController
            scan?.presenter = formController
            presenter.present(formController, animated: true)
            if let sampleScan { scan?.read(sampleScan.pages) }
        } catch {
            let alert = UIAlertController(title: String(localized: "Couldn't open"), message: NetworkFailure.message(error), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            presenter.present(alert, animated: true)
        }
    }

    @MainActor
    static func myParticipantId(_ ledger: Ledger) -> EntityID? {
        let store = AppServices.store
        return try? store.writer.read { db in
            try Member.filter(GRDB.Column("ledgerId") == ledger.id.description && GRDB.Column("actorId") == store.actorId.description)
                .fetchOne(db)?.participantId
        }
    }
}
