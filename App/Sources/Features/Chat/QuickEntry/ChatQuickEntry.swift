import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

// The on-device prediction above a ledger chat's composer: while the user types a line that looks like an expense, Apple's on-device
// model reads it, and Record writes it here without the assistant. Devices without the model never show it; sending goes to the assistant as before.
@MainActor
final class ChatQuickEntry {
    private struct Prediction {
        var line: String
        var me: String
        var entry: QuickEntryModel.Entry
        var category: String?
        var card: ExpenseProposal
    }

    private weak var controller: ChatViewController?
    private let view = QuickEntryCardView()
    private var task: Task<Void, Never>?
    private var shown: Prediction?
    private var prewarmed = false

    var occupiedHeight: CGFloat { shown == nil || view.superview == nil ? 0 : view.bounds.height + Spacing.s }

    func attach(to controller: ChatViewController) {
        self.controller = controller
        view.alpha = 0
        view.onRecord = { [weak self] in self?.record() }
        view.onEdit = { [weak self] in self?.edit() }
        let composer = controller.composer
        composer.onTextChange = { [weak self] in self?.update($0) }
        let attachments = composer.onAttachmentsChange
        composer.onAttachmentsChange = { [weak self, weak composer] in
            attachments?()
            if let composer { self?.update(composer.text) }
        }
        let send = composer.onSend
        composer.onSend = { [weak self] text in
            self?.dismiss()
            send?(text)
        }
    }

    func update(_ text: String) {
        task?.cancel()
        guard let ledger = eligibleLedger(), QuickEntryText.looksLikeExpense(text) else { return dismiss() }
        if !prewarmed { prewarmed = true; QuickEntryModel.prewarm() }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if shown?.line == line { return }
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            let people = self.people(in: ledger)
            guard let entry = try? await QuickEntryModel.read(line, members: people.names, me: people.me), !Task.isCancelled else { return }
            show(Prediction(line: line, me: people.me, entry: entry, category: Self.category(for: entry), card: card(entry, ledger: ledger, me: people.me)))
        }
    }

    func dismiss() {
        task?.cancel()
        guard shown != nil else { return }
        shown = nil
        animate { self.view.alpha = 0 } completion: { [weak self] in
            guard self?.shown == nil else { return }
            self?.view.removeFromSuperview()
            self?.controller?.view.setNeedsLayout()
        }
    }

    // Called from the chat's layout pass: the card sits above the composer at the composer's inset.
    func layout() {
        guard let controller, view.superview === controller.view else { return }
        let composer = controller.composer.convert(controller.composer.bounds, to: controller.view)
        let width = composer.width - 32
        let height = view.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
                                                  verticalFittingPriority: .fittingSizeLevel).height
        view.frame = CGRect(x: composer.minX + 16, y: composer.minY - Spacing.s - height, width: width, height: height)
    }

    private func show(_ prediction: Prediction) {
        guard let controller, controller.composer.text.trimmingCharacters(in: .whitespacesAndNewlines) == prediction.line else { return }
        let entering = shown == nil
        shown = prediction
        view.configure(.init(category: prediction.category, title: prediction.entry.merchant, amount: amountText(prediction),
                             people: peopleText(prediction.entry.people, me: prediction.me)))
        if view.superview !== controller.view { controller.view.insertSubview(view, belowSubview: controller.composer) }
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        guard entering else { return }
        view.transform = CGAffineTransform(translationX: 0, y: 12)
        animate { self.view.alpha = 1; self.view.transform = .identity }
    }

    private func record() {
        guard let controller, let prediction = shown, let ledger = eligibleLedger() else { return }
        let store = controller.session.store
        Task {
            do {
                guard try await ExpenseRateCompletion.ensure(currency: prediction.card.currency, ledgerId: ledger.id, from: controller, store: store) else { return }
                let draft = try prediction.card.draft(ledgerId: ledger.id, participants: store.participants(ledgerId: ledger.id))
                let (messageId, _) = try store.recordQuickEntry(draft, card: prediction.card, conversationId: controller.session.conversation.id)
                controller.composer.clear()
                dismiss()
                controller.pinnedToBottom = true
                Toast.show(String(localized: "Recorded \(prediction.entry.merchant)"), detail: amountText(prediction), style: .success) {
                    try store.undoQuickEntry(messageId: messageId)
                }
            } catch {
                controller.showFailure(String(localized: "Couldn't record the expense"), error)
            }
        }
    }

    private func edit() {
        guard let controller, let prediction = shown, let ledger = eligibleLedger() else { return }
        let store = controller.session.store
        guard var draft = try? prediction.card.draft(ledgerId: ledger.id, participants: store.participants(ledgerId: ledger.id)) else { return }
        draft.source = .manual
        let conversationId = controller.session.conversation.id
        ExpenseForm.present(from: controller, ledger: ledger, draft: draft, onSaved: { [weak self] _ in
            self?.controller?.composer.clear()
            self?.dismiss()
        }, save: { draft in
            _ = try store.recordQuickEntry(draft, card: prediction.card, conversationId: conversationId)
        })
    }

    private func eligibleLedger() -> Ledger? {
        guard let controller, QuickEntryModel.isReady, controller.editingMessage == nil, controller.composer.attachmentCount == 0,
              let ledger = controller.session.scope.ledger,
              (try? controller.session.store.writer.read({ try LedgerStore.isLedgerReadOnly($0, ledgerId: ledger.id) })) == false else { return nil }
        return ledger
    }

    private func people(in ledger: Ledger) -> (names: [String], me: String) {
        let store = AppServices.store
        let participants = (try? store.participants(ledgerId: ledger.id)) ?? []
        let mine = ExpenseForm.myParticipantId(ledger)
        let me = participants.first { $0.id == mine }?.name ?? participants.first?.name ?? ""
        return (participants.map(\.name), me)
    }

    private func card(_ entry: QuickEntryModel.Entry, ledger: Ledger, me: String) -> ExpenseProposal {
        let name = { (person: QuickEntryText.Person) in if case .member(let name) = person { name } else { me } }
        return ExpenseProposal(merchant: entry.merchant, amount: "\(entry.amount)", currency: entry.currency ?? ledger.defaultCurrency,
                               payer: name(entry.people.payer), consumers: entry.people.consumers?.map(name), category: Self.category(for: entry))
    }

    private static func category(for entry: QuickEntryModel.Entry) -> String? {
        let history = (try? AppServices.store.writer.read { try LedgerStore.fetchLastCategory($0, merchant: entry.merchant) }) ?? nil
        return CategoryGuess.pick(history: history, plan: nil, keyword: CategoryPresets.preset(for: entry.merchant)?.id, model: entry.category)?.category
    }

    private func amountText(_ prediction: Prediction) -> String {
        let money = Money(parsing: prediction.card.amount, currency: prediction.card.currency).map(\.formatted) ?? prediction.card.amount
        return prediction.category.flatMap(CategoryPresets.displayName(for:)).map { "\(money) · \($0)" } ?? money
    }

    private func peopleText(_ people: QuickEntryText.People, me: String) -> String {
        let name = { (person: QuickEntryText.Person) in if case .member(let name) = person, name != me { name } else { String(localized: "Me") } }
        let split: String
        switch people.consumers {
        case nil: split = String(localized: "Split among everyone")
        case [.me]?: split = String(localized: "Just me")
        case let consumers?: split = String(localized: "Split: \(consumers.map(name).joined(separator: ", "))")
        }
        guard people.payer != .me else { return split }
        return "\(String(localized: "\(name(people.payer)) paid")) · \(split)"
    }

    private func animate(_ changes: @escaping () -> Void, completion: (() -> Void)? = nil) {
        UIView.animate(springDuration: 0.35, bounce: 0.15, options: [.allowUserInteraction, .beginFromCurrentState], animations: changes) { _ in completion?() }
    }
}
