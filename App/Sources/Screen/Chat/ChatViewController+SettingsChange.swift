import Foundation
import LedgerPersistence
import UIKit

extension ChatViewController {
    func settingsChangeConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            cell.contentConfiguration = settingsChangeCard(message)
        }
    }

    private func settingsContext() -> SettingsWriter.Context {
        SettingsWriter.Context(ledgerId: session.scope.ledger?.id, store: session.store, presenter: self)
    }

    private func settingsChangeCard(_ message: Message) -> SettingsChangeCardConfiguration {
        let context = settingsContext()
        let rows = Result {
            try SettingsChange.decode(message.payload ?? "").items.map { item in
                SettingsChangeCardConfiguration.Row(
                    title: SettingsLabels.title(item.id),
                    from: SettingsLabels.value(item.id, try SettingsWriter.read(item.id, context)),
                    to: SettingsLabels.value(item.id, item.value),
                    pro: SettingsWriter.needsPro(item.id, item.value) && !BillingModel.shared.isPro
                )
            }
        }
        return SettingsChangeCardConfiguration(
            rows: rows, state: message.proposalState ?? .dismissed, readOnly: isReadOnlyLedger, applying: acceptingProposal == message.id,
            onApply: { [weak self] in self?.applySettings(message) },
            onDismiss: { [weak self] in self?.session.dismiss(message) }
        )
    }

    // Pro settings ask for Pro first; a closed paywall leaves the card pending with nothing written.
    private func applySettings(_ message: Message) {
        guard acceptingProposal == nil, let change = try? SettingsChange.decode(message.payload ?? "") else { return }
        guard !change.needsPro || BillingModel.shared.isPro else {
            present(PaywallViewController(context: .settings(.pro), onFinish: { [weak self] in
                if BillingModel.shared.isPro { self?.applySettings(message) }
            }), animated: true)
            return
        }
        let context = settingsContext()
        acceptingProposal = message.id
        reconfigure(kind: .settingsChange)
        Task {
            defer {
                acceptingProposal = nil
                reconfigure(kind: .settingsChange)
            }
            do {
                try await SettingsChange.apply(change.items, check: { try SettingsWriter.check($0, $1, context) }, read: { try SettingsWriter.read($0, context) }, write: { id, value in
                    try await SettingsWriter.writers[id]?(value, context)
                })
                try session.store.acceptSettingsChange(messageId: message.id)
            } catch {
                showFailure(String(localized: "Couldn't change the settings"), error)
            }
        }
    }
}
