import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

extension ChatViewController {
    func importProposalConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            cell.contentConfiguration = importCard(message)
        }
    }

    private func importCard(_ message: Message) -> ImportProposalCardConfiguration {
        // The ledger the card names or created; a ledger chat may import into a new ledger, so its own ledger is only the fallback.
        let target = message.targetLedgerId.flatMap { id in try? session.store.writer.read { try Ledger.fetchOne($0, key: id.description) } }
            ?? session.scope.ledger
        let state = message.proposalState ?? .dismissed
        let summary: Result<ImportProposalCardConfiguration.Summary, Error> = Result {
            ImportProposalCardConfiguration.summary(try ImportProposal.decode(message.payload ?? ""), ledgerName: target?.name)
        }
        // From the ledger's own chat the ledger is the screen below, so only another ledger gets Open Ledger.
        var onOpen: (@MainActor () -> Void)?
        if state == .accepted, let target, session.scope.ledger?.id != target.id {
            onOpen = { [weak self] in self?.openLedger(target) }
        }
        return ImportProposalCardConfiguration(
            summary: summary, state: state, readOnly: isReadOnlyLedger, importing: acceptingProposal == message.id,
            expanded: expandedImports.contains(message.id),
            onImport: { [weak self] in self?.acceptImport(message) },
            onDismiss: { [weak self] in self?.session.dismiss(message) },
            onToggle: { [weak self] in self?.toggleImportRows(message.id) },
            onOpen: onOpen)
    }

    private func toggleImportRows(_ id: EntityID) {
        retainVisibleBottom()
        if expandedImports.remove(id) == nil { expandedImports.insert(id) }
        refreshPlaceRow(for: id)
    }

    private func acceptImport(_ message: Message) {
        guard acceptingProposal == nil else { return }
        acceptingProposal = message.id
        reconfigure(kind: .importProposal)
        Task {
            defer {
                acceptingProposal = nil
                reconfigure(kind: .importProposal)
            }
            await session.syncCards()
            do { try session.acceptImport(message) } catch { showFailure(String(localized: "Couldn't import the file"), error) }
        }
    }
}
