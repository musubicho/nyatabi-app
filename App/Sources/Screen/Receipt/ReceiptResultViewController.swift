import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

final class ReceiptResultViewController: UIViewController {
    private struct Snapshot: Sendable {
        var status: ReceiptStatus?
        var card: Message?
        var reply: String?
        var readOnly = false
    }

    private let page = ReceiptResultView()
    let ledger: Ledger
    private let receiptId: EntityID
    private let note: String
    private let store = AppServices.store
    private var recognizeOnAppear: Bool
    private var readOnly: Bool
    private lazy var session: ChatSession? = {
        let session = try? ChatSession(scope: .ledger(ledger))
        session?.onStreamingStateChange = { [weak self] in
            guard let self else { return }
            if self.session?.isStreaming != true { starting = false }
            render()
        }
        return session
    }()
    private var observation: AnyDatabaseCancellable?
    private var snapshot = Snapshot()
    private var starting = false
    private var shownCard: EntityID?
    private var placeCandidates: [Candidate]?
    private var placeSearch: EntityID?
    private var placeChoice: ProposalPlaceChoice?
    private var planChoice: ProposalPlanChoice?
    private lazy var discardItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
        UIAction(title: String(localized: "Discard Receipt"), image: MusubiIcon.uiImage(for: "trash"), attributes: .destructive) { [weak self] _ in self?.discard() },
    ]))

    private var hasOriginal: Bool {
        FileManager.default.fileExists(atPath: store.receiptDirectory.appending(path: "\(receiptId.description)/original").path)
    }

    init(ledger: Ledger, receiptId: EntityID, recognize: Bool, readOnly: Bool, note: String = "") {
        self.ledger = ledger
        self.receiptId = receiptId
        self.note = note
        self.readOnly = readOnly
        recognizeOnAppear = recognize && !readOnly
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Receipt")
        navigationItem.largeTitleDisplayMode = .never
        let pages = (try? store.receiptThumbnails(id: receiptId)) ?? (try? store.receiptImages(id: receiptId, original: false)) ?? (try? store.receiptImages(id: receiptId))
        page.state.image = pages.flatMap(ReceiptPages.image)
        page.state.remote = !hasOriginal
        bindActions()
        observation = ValueObservation.tracking { [receiptId, ledger] db in
            let status = try LedgerStore.receipts(db, ledgerId: ledger.id).first { $0.receipt.id == receiptId }
            let reply = try status?.runId.flatMap { runId in
                try String.fetchOne(db, sql: """
                    SELECT text FROM message WHERE agentRunId = ? AND role = 'assistant' AND kind = 'text' AND text <> ''
                    ORDER BY createdAt DESC LIMIT 1
                    """, arguments: [runId])
            }
            return Snapshot(status: status, card: try LedgerStore.receiptProposal(db, receiptId: receiptId), reply: reply, readOnly: try LedgerStore.isLedgerReadOnly(db, ledgerId: ledger.id))
        }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] snapshot in
            self?.readOnly = snapshot.readOnly
            self?.snapshot = snapshot
            self?.render()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func loadView() {
        view = page
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !AISource.needsSignIn { session?.resume() }
        render()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard recognizeOnAppear else { return }
        recognizeOnAppear = false
        recognize()
    }

    private func bindActions() {
        page.onZoom = { [weak self] in self?.zoom() }
        page.onAccept = { [weak self] in self?.accept() }
        page.onEdit = { [weak self] in self?.edit() }
        page.onRevise = { [weak self] in self?.revise() }
        page.onRetry = { [weak self] in self?.recognize() }
        page.onManual = { [weak self] in self?.writeExpense(nil, cardId: nil) }
        page.onSignIn = { [weak self] in
            self?.present(LoginViewController { [weak self] in
                self?.render()
                self?.recognize()
            }, animated: true)
        }
        page.onOpenExpense = { [weak self] in self?.openExpense() }
        page.onOpenPlan = { [weak self] in self?.openPlan() }
        page.onSelectPlan = { [weak self] plan in
            self?.planChoice = plan.map { .plan($0.id) } ?? .declined
            self?.render()
        }
        page.onSelectPlace = { [weak self] candidate in
            self?.placeChoice = candidate.map(ProposalPlaceChoice.candidate) ?? .declined
            self?.render()
        }
    }

    private func render() {
        var state = page.state
        state.canAct = !readOnly
        state.canRecognize = !readOnly && hasOriginal
        state.planRow = nil
        state.placeRow = nil
        state.phase = phase(into: &state)
        navigationItem.rightBarButtonItem = !readOnly && snapshot.status?.receipt.isUnprocessed == true ? discardItem : nil
        // The run ends a moment before its failure reaches the database; keep the retry text until the card changes.
        state.reconnecting = session?.status == .reconnecting || (state.reconnecting && session?.isStreaming != true)
        page.state = state
    }

    private func phase(into state: inout ReceiptResultState) -> ReceiptResultState.Phase {
        guard let status = snapshot.status else { return .loading }
        if let expenseId = status.receipt.expenseId { return recorded(expenseId, into: &state) }
        if let planId = status.receipt.planId {
            guard let plan = try? store.writer.read({ try Plan.fetchOne($0, key: planId.description) }), plan.deletedAt == nil else {
                return .notice(String(localized: "This plan was deleted"))
            }
            return .planned(plan)
        }
        if let card = snapshot.card { return proposal(card, into: &state) }
        if status.runStatus == "running" || (starting && session?.isStreaming == true) { return .recognizing }
        if !hasOriginal { return .idle(nil) }
        if AISource.needsSignIn { return .signedOut }
        if status.runStatus == nil { return .idle(AISource.unavailableReason) }
        return .failed(status.failureDetail(reply: snapshot.reply))
    }

    private func recorded(_ expenseId: EntityID, into state: inout ReceiptResultState) -> ReceiptResultState.Phase {
        do {
            guard let expense = try store.writer.read({ try Expense.fetchOne($0, key: expenseId.description) }), expense.deletedAt == nil else {
                return .notice(String(localized: "This expense was deleted"))
            }
            let draft = try store.editableExpense(id: expenseId).draft
            let preview = try ProposalPreview.make(draft: draft, participants: try store.participants(ledgerId: ledger.id), ledger: ledger, store: store)
            let (plan, place) = try store.writer.read { db in
                let expense = try Expense.fetchOne(db, key: expenseId.description)
                return (try expense?.planId.flatMap { try Plan.fetchOne(db, key: $0.description) },
                        try expense?.placeId.flatMap { try Place.fetchOne(db, key: $0.description) })
            }
            state.planRow = plan.map { .fixed($0) }
            state.placeRow = place.map { .fixed(name: [$0.name, $0.branch].compactMap { $0 }.joined(separator: " "), subtitle: $0.address) }
            return .recorded(preview)
        } catch {
            return .notice(NetworkFailure.message(error))
        }
    }

    private func proposal(_ card: Message, into state: inout ReceiptResultState) -> ReceiptResultState.Phase {
        if shownCard != card.id {
            shownCard = card.id
            placeCandidates = nil
            placeChoice = nil
            planChoice = nil
        }
        if card.kind == .booking {
            let proposal = Result { try BookingProposal.decode(card.payload ?? "") }
            let payment = (try? proposal.get().payment).map { payment in
                Result {
                    let json = String(decoding: try JSONEncoder().encode(payment), as: UTF8.self)
                    return try ProposalPreview.make(payload: json, createdAt: card.createdAt, ledger: ledger, store: store).get()
                }
            }
            state.myName = store.myName(in: ledger.id)
            return .booking(proposal, payment: payment)
        }
        let preview = ProposalPreview.make(payload: card.payload, createdAt: card.createdAt, ledger: ledger, store: store)
        let decoded = try? ExpenseProposal.decode(card.payload ?? "")
        let occurredAt = (try? preview.get())?.occurredAt ?? card.createdAt
        if ledger.isTrip {
            let plans = (try? store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }) ?? []
            state.planRow = .pending(decoded, plans: plans, ledger: ledger, occurredAt: occurredAt, choice: planChoice)
        }
        if let hint = decoded?.place {
            if placeCandidates == nil, placeSearch != card.id { searchPlace(hint, card: card, occurredAt: occurredAt) }
            state.placeRow = ProposalPlaceRow(hint: hint, candidates: placeCandidates, choice: placeChoice)
        }
        return .expense(preview)
    }

    private func searchPlace(_ hint: PlaceHint, card: Message, occurredAt: Date) {
        placeSearch = card.id
        Task { [weak self, ledger] in
            let found = await PlaceSearch.search(hint: hint, ledgerId: ledger.id, occurredAt: occurredAt, receiptRunId: card.agentRunId)
            guard let self, shownCard == card.id, placeCandidates == nil else { return }
            placeCandidates = found
            render()
        }
    }

    private func recognize() {
        guard !readOnly else { return }
        guard !AISource.needsSignIn else { return askSignIn() }
        guard let status = snapshot.status, let session else { return }
        withAIConsent { [self] in
            do {
                starting = true
                try session.recognizeReceipt(status, note: note)
                render()
            } catch {
                starting = false
                let alert = UIAlertController(title: String(localized: "Receipt saved but can't be read right now"), message: NetworkFailure.message(error), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "Try Later"), style: .cancel))
                alert.addLocalAISettings(from: self)
                present(alert, animated: true)
            }
        }
    }

    private func askSignIn() {
        presentSignIn(.receipt, onManual: { [weak self] in self?.writeExpense(nil, cardId: nil) }, onSignedIn: { [weak self] in
            self?.render()
            self?.recognize()
        })
    }

    private func accept() {
        guard let card = snapshot.card, let session, !page.state.busy else { return }
        page.state.busy = true
        Task {
            defer { page.state.busy = false }
            do {
                if card.kind == .booking {
                    if let payment = try BookingProposal.decode(card.payload ?? "").payment {
                        guard try await ExpenseRateCompletion.ensure(currency: payment.currency, ledgerId: ledger.id, from: self) else { return }
                    }
                    await session.syncCards()
                    try session.acceptBooking(card)
                    return
                }
                let proposal = try ExpenseProposal.decode(card.payload ?? "")
                guard try await ExpenseRateCompletion.ensure(currency: proposal.currency, ledgerId: ledger.id, from: self) else { return }
                await session.syncCards()
                let place = proposal.place.flatMap { ProposalPlaceRow.chosen(hint: $0, candidates: placeCandidates, choice: placeChoice) }
                try session.accept(card, place: place, plan: planChoice)
            } catch PlanError.notFound {
                fail(message: String(localized: "The plans have changed. Please send it again."))
            } catch {
                fail(message: NetworkFailure.message(error))
            }
        }
    }

    private func edit() {
        guard let card = snapshot.card, let proposal = try? ExpenseProposal.decode(card.payload ?? "") else { return }
        do {
            let participants = try store.participants(ledgerId: ledger.id)
            var draft = try proposal.draft(ledgerId: ledger.id, participants: participants, now: card.createdAt)
            draft.planId = switch planChoice {
            case .plan(let id): id
            case .declined: nil
            case nil: proposal.matchPlan(in: (try? store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }) ?? [])?.id
            }
            writeExpense(draft, cardId: card.id)
        } catch {
            fail(message: NetworkFailure.message(error))
        }
    }

    private func writeExpense(_ draft: ExpenseDraft?, cardId: EntityID?) {
        ExpenseForm.present(from: self, ledger: ledger, draft: draft, save: { [session, store, receiptId] draft in
            if let session { try await session.saveReceiptExpense(draft, receiptId: receiptId, cardId: cardId) }
            else { try store.saveReceiptExpense(draft, receiptId: receiptId, cardId: cardId) }
        })
    }

    private func revise() {
        guard let card = snapshot.card, let chat = try? ChatViewController(ledger: ledger) else { return }
        chat.revise(card: card.id)
        navigationController?.pushViewController(chat, animated: true)
    }

    private func openExpense() {
        guard let expenseId = snapshot.status?.receipt.expenseId else { return }
        navigationController?.pushViewController(ExpenseDetailViewController(expenseId: expenseId, myParticipantId: ExpenseForm.myParticipantId(ledger)), animated: true)
    }

    private func openPlan() {
        guard case .planned(let plan) = page.state.phase else { return }
        let controller = LedgerViewController(ledger: ledger)
        controller.journeyTarget = plan.startDate
        navigationController?.pushViewController(controller, animated: true)
    }

    private func discard() {
        if session?.isStreaming == true { session?.stop() }
        guard discardReceipt(id: receiptId) else { return }
        navigationController?.popViewController(animated: true)
    }

    private func zoom() {
        guard let image = page.state.image else { return }
        let data = (try? store.receiptImages(id: receiptId)) ?? (try? store.receiptImages(id: receiptId, original: false)) ?? []
        let images = data.compactMap(UIImage.init(data:))
        guard let receipt = snapshot.status?.receipt else { return }
        let preview = ReceiptMedia.viewer(pages: images.isEmpty ? [image] : images, receipt: receipt, store: store) { [weak self] in self?.openExpense() }
        preview.sourceView = { [weak self] _ in self?.page.zoomSource }
        preview.present(from: self)
    }

    private func fail(message: String) {
        let alert = UIAlertController(title: String(localized: "Couldn't record the expense"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}

extension UIViewController {
    @discardableResult
    func discardReceipt(id: EntityID) -> Bool {
        do {
            try AppServices.store.dismissReceipt(id: id)
        } catch {
            let alert = UIAlertController(title: String(localized: "Couldn't discard"), message: NetworkFailure.message(error), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
            return false
        }
        Toast.show(String(localized: "Receipt discarded")) {
            try AppServices.store.restoreReceipt(id: id)
        }
        return true
    }
}
