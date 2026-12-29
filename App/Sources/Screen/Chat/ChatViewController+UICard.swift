import AgentClient
import AppDiagnostics
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

// show_card cards: run on the device that made them while they are open, read-only elsewhere, a summary once they settle.
extension ChatViewController {
    func uiCardConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            cell.contentConfiguration = uiCardConfiguration(message)
        }
    }

    private func uiCardConfiguration(_ message: Message) -> UIContentConfiguration? {
        guard let payload = UICardPayload.decode(message.payload) else { return nil }
        let mode: UICardConfiguration.Mode = switch message.proposalState {
        case .drafting: .draft
        case .pending where payload.device == session.store.actorId.description && !isReadOnlyLedger: .live
        case .pending: .readOnly
        default: .frozen
        }
        if mode != .live, mode != .draft { uiCards.close(message.id) }
        var configuration = UICardConfiguration(payload: payload, mode: mode)
        if mode == .readOnly, isReadOnlyLedger, payload.device == session.store.actorId.description { configuration.readOnlyNote = String(localized: "Reopen it first.") }
        if mode == .live, let run = uiCards.existing(message.id) {
            configuration.tree = run.tree
            configuration.failed = run.failed
        }
        let context = settingsContext()
        let bound = UICardRenderer.find("Setting", in: configuration.tree).compactMap { $0.props["id"]?.string }
        configuration.settings = Dictionary(bound.compactMap { id in (try? SettingsWriter.read(id, context)).flatMap { $0.map { (id, $0) } } },
                                            uniquingKeysWith: { $1 })
        configuration.actions = uiCardActions(message.id, payload)
        return configuration
    }

    private var cardScope: CardSession.Scope { session.scope.ledger == nil ? .home : .ledger }

    private func settingsContext() -> SettingsWriter.Context {
        SettingsWriter.Context(ledgerId: session.scope.ledger?.id, store: session.store, presenter: self)
    }

    private func uiCardActions(_ id: EntityID, _ payload: UICardPayload) -> UICardActions {
        let ledger = session.scope.ledger
        return UICardActions(
            event: { [weak self] node, event, value in
                self?.runCard(id, payload) { try await $0.dispatch(node: node, event: event, value: value) }
            },
            setting: { [weak self] setting, value in self?.writeCardSetting(id, payload, setting, value) },
            openScreen: { [weak self] screen in
                guard let self, let screen = SettingsScreen(rawValue: screen) else { return }
                SettingsRoute.open(screen, ledger: ledger, from: self)
            },
            screenTitle: { screen in SettingsScreen(rawValue: screen).map { SettingsRoute.title($0, ledger: ledger) } },
            openExpense: { [weak self] expense in
                guard let self, let expenseId = EntityID(expense) else { return }
                let ledgerId = try? session.store.writer.read { try Expense.fetchOne($0, key: expenseId.description)?.ledgerId }
                openExpense(expenseId, ledgerId: ledgerId ?? nil)
            },
            submit: { [weak self] node in self?.submitCard(id, payload, node) }
        )
    }

    private func cardSettings() -> [String: AgentValue] {
        let data = try? SettingsRegistry.snapshot(ledgerId: session.scope.ledger?.id.description, store: session.store)
        return data.flatMap { try? JSONDecoder().decode([String: AgentValue].self, from: $0) } ?? [:]
    }

    // Runs one event in the card, keeps the tree it draws next and saves it with the hooks, so the card reopens as the user left it.
    private func runCard(_ id: EntityID, _ payload: UICardPayload, _ step: @escaping @Sendable (CardSession) async throws -> CardSession.Render) {
        Task {
            do {
                let render = try await uiCards.perform(id, payload, scope: cardScope, settings: { [weak self] in self?.cardSettings() ?? [:] }, step)
                saveCard(id, tree: render.tree, hooks: render.hooks)
            } catch {
                await NetworkDiagnostics.shared.record(.init("chat.uiCard"), phase: "failed", error: error)
            }
            reconfigureCard(id)
        }
    }

    private func saveCard(_ id: EntityID, tree: [CardSession.Node], hooks: AgentValue) {
        uiCards.store(id, tree: tree, hooks: hooks)
        do {
            func json(_ value: some Encodable) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) }
            try session.store.saveUICardState(messageId: id, tree: json(tree), hooks: json(hooks))
        } catch {
            Task { await NetworkDiagnostics.shared.record(.init("chat.uiCard.save"), phase: "failed", error: error) }
        }
    }

    // A bound setting changes at once, through the same writer as its settings screen (permission prompts included). Pro values ask
    // for Pro first. The card then reads the new value back, and the change is recorded for the summary and the next turn.
    private func writeCardSetting(_ id: EntityID, _ payload: UICardPayload, _ setting: String, _ value: String) {
        guard !SettingsWriter.needsPro(setting, value) || BillingModel.shared.isPro else {
            present(PaywallViewController(context: .settings(.pro), onFinish: { [weak self] in
                if BillingModel.shared.isPro { self?.writeCardSetting(id, payload, setting, value) } else { self?.reconfigureCard(id) }
            }), animated: true)
            return
        }
        let context = settingsContext()
        Task {
            let old: String?
            do {
                try SettingsWriter.check(setting, value, context)
                old = try SettingsWriter.read(setting, context)
                guard old != value else { return reconfigureCard(id) }
                try await SettingsWriter.writers[setting]?(value, context)
                guard try SettingsWriter.read(setting, context) == value else { throw SettingsChangeError.notApplied(setting) }
            } catch {
                showFailure(String(localized: "Couldn't change the setting"), error)
                return reconfigureCard(id)
            }
            // The setting changed: a failure to note it on the card is a diagnostic, not a failed change.
            do { try session.store.recordUICardChange(messageId: id, setting: setting, from: old, to: value) } catch {
                await NetworkDiagnostics.shared.record(.init("chat.uiCard.change"), phase: "failed", error: error)
            }
            Toast.show(String(localized: "\(SettingsLabels.title(setting)) changed to \(SettingsLabels.value(setting, value))"), style: .success)
            // The card's logic reads the new value (useSetting), loading the card first if this is its first tap.
            let settings = cardSettings()
            runCard(id, payload) { try await $0.settings(settings) }
        }
    }

    // Submit runs the card's own submit step, then sends the user's reply as a pick card's answer does: the bubble says what the
    // card's summary and the changes say, the model gets the named inputs.
    private func submitCard(_ id: EntityID, _ payload: UICardPayload, _ node: String) {
        guard answeringChoice != id else { return }
        Task {
            do {
                let submitted = try await uiCards.perform(id, payload, scope: cardScope, settings: { [weak self] in self?.cardSettings() ?? [:] }) { try await $0.submit() }
                saveCard(id, tree: submitted.tree, hooks: submitted.hooks)
                let stored = try await session.store.writer.read { try Message.fetchOne($0, key: id.description) }
                let changes = UICardPayload.decode(stored?.payload)?.changes ?? []
                let label = UICardRenderer.find("Submit", in: submitted.tree).first?.props["label"]?.string ?? String(localized: "Done")
                let text = UICardSummary.bubble(summary: submitted.summary, changes: changes, label: label)
                let values = String(decoding: try JSONEncoder().encode(submitted.values), as: UTF8.self)
                sendChoice(try ChoiceAnswer(messageId: id, scene: .card, values: [values], label: String(text.prefix(300))), text: text)
            } catch {
                await NetworkDiagnostics.shared.record(.init("chat.uiCard.submit"), phase: "failed", error: error)
                showFailure(String(localized: "Couldn't send the card"), error)
            }
            reconfigureCard(id)
        }
    }

    func reconfigureCard(_ id: EntityID) {
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(Item(id: id)) != nil else { return }
        snapshot.reconfigureItems([Item(id: id)])
        dataSource.apply(snapshot, animatingDifferences: true)
    }
}
