import LedgerDomain
import LedgerPersistence
import UIKit

extension ChatViewController {
    private static let cardKinds: Set<MessageKind> = [.proposal, .repayment, .ledgerProposal, .planProposal, .planChanges, .booking]

    func turnActions(for messageId: EntityID) -> [UIMenuElement] {
        guard let user = latestUserMessage, user.id == messageId, !session.isStreaming, session.fakeReply == nil, !isReadOnlyLedger,
              editingMessage == nil else { return [] }
        return [
            UIAction(title: String(localized: "Edit"), image: MusubiIcon.uiImage(for: "pencil")) { [weak self] _ in self?.beginEdit(user) },
            UIAction(title: String(localized: "Retry"), image: MusubiIcon.uiImage(for: "arrow.clockwise")) { [weak self] _ in
                self?.confirmRemoval(after: user) { self?.restart(user, text: nil) }
            },
        ]
    }

    func sendAgain() {
        guard let user = latestUserMessage else { return }
        confirmRemoval(after: user) { [weak self] in self?.restart(user, text: nil) }
    }

    func isDimmedForEdit(_ messageId: EntityID) -> Bool {
        guard let editing = editingMessage, let message = messages[messageId] else { return false }
        return message.createdAt > editing.createdAt
    }

    func sendEdit(_ text: String) {
        guard let user = editingMessage else { return }
        confirmRemoval(after: user) { [weak self] in
            guard let self, restart(user, text: text, places: composer.agentPlaces) else { return }
            endEdit()
        }
    }

    func endEdit() {
        guard editingMessage != nil else { return }
        editingMessage = nil
        composer.retainedPhotoCount = 0
        composer.text = draftBeforeEdit
        composer.restoreAttachments(attachmentsBeforeEdit)
        composer.input.selectedRange = selectionBeforeEdit
        draftBeforeEdit = ""
        attachmentsBeforeEdit = []
        reconfigureAll()
        setNeedsUpdateProperties()
    }

    private var latestUserMessage: Message? {
        messages.values.filter { $0.role == .user }.max { ($0.createdAt, $0.id.rawValue) < ($1.createdAt, $1.id.rawValue) }
    }

    private func beginEdit(_ user: Message) {
        draftBeforeEdit = composer.text
        attachmentsBeforeEdit = composer.attachments
        selectionBeforeEdit = composer.input.selectedRange
        editingMessage = user
        composer.retainedPhotoCount = (try? session.store.messagePhotos(messageId: user.id).count) ?? 0
        composer.text = user.text
        composer.restoreAttachments(user.places.map { ComposerAttachment(content: .place($0)) })
        composer.focusInput(true)
        reconfigureAll()
        setNeedsUpdateProperties()
    }

    @discardableResult
    private func restart(_ user: Message, text: String?, places: [Candidate]? = nil) -> Bool {
        do {
            try session.restart(user, text: text, places: places)
            pinnedToBottom = true
            return true
        } catch {
            let alert = UIAlertController(title: String(localized: "Couldn't retry"), message: NetworkFailure.message(error), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
            return false
        }
    }

    private func confirmRemoval(after user: Message, then remove: @escaping () -> Void) {
        let cards = messages.values.filter { $0.createdAt > user.createdAt && Self.cardKinds.contains($0.kind) }
        guard !cards.isEmpty else { return remove() }
        let recorded = cards.contains { $0.proposalState == .accepted }
        let sheet = UIAlertController(title: String(localized: "Replace this reply?"),
                                      message: recorded ? String(localized: "The reply and its cards will be removed. Expenses you already recorded stay in the ledger.")
                                                        : String(localized: "The reply and its cards will be removed."),
                                      preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: String(localized: "Remove and Send"), style: .destructive) { _ in remove() })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = composer
        present(sheet, animated: true)
    }
}
