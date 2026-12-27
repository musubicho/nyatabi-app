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
        let summary = Result { try importSummary(message, target: target).summary }
        // From the ledger's own chat the ledger is the screen below, so only another ledger gets Open Ledger.
        var onOpen: (@MainActor () -> Void)?
        if state == .accepted, let target, session.scope.ledger?.id != target.id {
            onOpen = { [weak self] in self?.openLedger(target) }
        }
        return ImportProposalCardConfiguration(
            summary: summary, state: state, readOnly: isReadOnlyLedger, importing: acceptingProposal == message.id,
            onImport: { [weak self] in self?.acceptImport(message) },
            onDismiss: { [weak self] in self?.session.dismiss(message) },
            onShowRows: { [weak self] in self?.showImportRows(message, target: target) },
            onOpen: onOpen)
    }

    // The card's numbers: the people and settlement currency of the ledger the rows go into (the card's new ledger, or
    // the existing one), and its rates plus any fetched for this card. A missing rate starts one fetch per card.
    private func importSummary(_ message: Message, target: Ledger?) throws -> (summary: ImportProposalCardConfiguration.Summary, myName: String?) {
        let proposal = try ImportProposal.decode(message.payload ?? "")
        let store = session.store
        let people: [String], settlement: String, stored: [String: Decimal], name: String, isTrip: Bool, myName: String?, members: Int
        let dates: (String?, String?)
        if let new = proposal.newLedger {
            var names: [String] = []
            for raw in [new.myName].compactMap({ $0 }) + new.members {
                let person = raw.trimmingCharacters(in: .whitespaces)
                if !person.isEmpty, !names.contains(where: { $0.caseInsensitiveCompare(person) == .orderedSame }) { names.append(person) }
            }
            (people, members) = (names, names.count)
            settlement = (new.settlementCurrency ?? new.currency).uppercased()
            (stored, name, isTrip, myName) = ([:], new.name, new.isTrip, new.myName)
            dates = (new.startsOn, new.endsOn)
        } else {
            guard let target else { throw ProposalError.notPending(.importCard) }
            let participants = try store.participants(ledgerId: target.id)
            let me = try store.myParticipantId(ledgerId: target.id)
            (people, members) = (participants.map(\.name), participants.count { !$0.isGuest })
            settlement = target.settlementCurrency
            stored = Dictionary(try store.writer.read { try LedgerStore.fetchRates($0, ledgerId: target.id) }.filter { $0.rate > 0 }.map { ($0.currency, $0.rate) }) { first, _ in first }
            (name, isTrip, myName) = (target.name, target.isTrip, participants.first { $0.id == me }?.name)
            dates = (target.startsOn, target.endsOn)
        }
        let fetched = importRates[message.id] ?? [:]
        let needed = proposal.currencies.filter { $0 != settlement && stored[$0] == nil }
        if needed.contains(where: { fetched[$0] == nil }) { fetchImportRates(message.id, settlement: settlement, currencies: needed) }
        let preview: ImportPreview
        do {
            preview = try ImportPreview(proposal, people: people, settlement: settlement, rates: stored.merging(fetched) { own, _ in own })
        } catch let error as ImportPreview.RowError { throw ImportError.row(error.row, error.error) }
        return (ImportProposalCardConfiguration.Summary(preview: preview, ledgerName: name, isNew: proposal.newLedger != nil, isTrip: isTrip, people: members,
                                                        fetchedRates: needed.filter { fetched[$0] != nil }, startsOn: dates.0, endsOn: dates.1), myName)
    }

    private func fetchImportRates(_ id: EntityID, settlement: String, currencies: [String]) {
        guard importRateFetches.insert(id).inserted else { return }
        Task {
            // Offline, the card keeps each currency's own total; Import fetches or asks again.
            guard let result = try? await ExchangeRateFetcher.fetch(settlement: settlement, currencies: currencies) else { return }
            importRates[id] = result.rates.filter { $0.value > 0 }
            reconfigure(kind: .importProposal)
        }
    }

    private func showImportRows(_ message: Message, target: Ledger?) {
        guard let (summary, myName) = try? importSummary(message, target: target) else { return }
        let file = (try? ImportProposal.decode(message.payload ?? "")).flatMap { proposal in
            try? session.store.writer.read { try String.fetchOne($0, sql: "SELECT name FROM messageFile WHERE id = ?", arguments: [proposal.file]) }
        }
        let controller = ImportPreviewViewController(
            preview: summary.preview, title: summary.ledgerName, subtitle: file, myName: myName,
            canImport: message.proposalState == .pending && !isReadOnlyLedger && acceptingProposal == nil,
            onImport: { [weak self] in self?.acceptImport(message) })
        let sheet = UINavigationController(rootViewController: controller)
        sheet.modalPresentationStyle = .pageSheet
        sheet.sheetPresentationController?.detents = [.large()]
        present(sheet, animated: true)
    }

    // Like an expense card, every currency gets its rate: before writing into an existing ledger (a cancelled rate prompt
    // imports nothing), and right after a new ledger is created, since its settlement currency exists only then.
    private func acceptImport(_ message: Message) {
        guard acceptingProposal == nil, let proposal = try? ImportProposal.decode(message.payload ?? "") else { return }
        let existing = proposal.newLedger == nil ? message.targetLedgerId ?? session.scope.ledger?.id : nil
        acceptingProposal = message.id
        reconfigure(kind: .importProposal)
        Task {
            defer {
                acceptingProposal = nil
                reconfigure(kind: .importProposal)
            }
            do {
                if let existing {
                    for currency in proposal.currencies {
                        guard try await ExpenseRateCompletion.ensure(currency: currency, ledgerId: existing, from: self, store: session.store) else { return }
                    }
                }
                await session.syncCards()
                let ledgerId = try session.acceptImport(message)
                guard existing == nil else { return }
                for currency in proposal.currencies {
                    _ = try await ExpenseRateCompletion.ensure(currency: currency, ledgerId: ledgerId, from: self, store: session.store)
                }
            } catch {
                showFailure(String(localized: "Couldn't import the file"), error)
            }
        }
    }
}
