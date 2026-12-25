import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

final class ReceiptResultViewController: UIViewController {
    private struct Snapshot: Sendable {
        var status: ReceiptStatus?
        var readOnly = false
    }

    private let page = ReceiptResultView()
    let ledger: Ledger
    let receiptId: EntityID
    private let note: String
    private let store = AppServices.store
    private let queue = ReceiptReadingQueue.shared
    private var recognizeOnAppear: Bool
    private var readOnly: Bool
    private var observation: AnyDatabaseCancellable?
    private var snapshot = Snapshot()
    private var shownReading: Date?
    private var placeCandidates: [Candidate]?
    private var placeSearch: Date?
    private var placeChoice: ProposalPlaceChoice?
    private var planChoice: ProposalPlanChoice?
    private lazy var discardItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
        UIAction(title: String(localized: "Discard Receipt"), musubi: "trash", attributes: .destructive) { [weak self] _ in self?.discard() },
    ]))

    private var hasOriginal: Bool {
        store.hasReceiptOriginal(id: receiptId)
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
            Snapshot(status: try LedgerStore.receipts(db, ledgerId: ledger.id).first { $0.receipt.id == receiptId },
                     readOnly: try LedgerStore.isLedgerReadOnly(db, ledgerId: ledger.id))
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
        render()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard recognizeOnAppear else { return }
        recognizeOnAppear = false
        if snapshot.status?.reading == nil { recognize() }
    }

    private func bindActions() {
        page.onZoom = { [weak self] in self?.zoom() }
        page.onAccept = { [weak self] in self?.accept() }
        page.onEdit = { [weak self] in self?.edit() }
        page.onRetry = { [weak self] in self?.recognize() }
        page.onManual = { [weak self] in self?.writeExpense(nil) }
        page.onSignIn = { [weak self] in
            self?.presentSignIn(style: .full) { [weak self] in
                self?.render()
                self?.recognize()
            }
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
        switch status.reading?.status {
        case .ready: if let reading = status.reading, let draft = reading.draft { return proposal(draft, readAt: reading.updatedAt, into: &state) }
        case .running: return .recognizing
        case .failed, nil: break
        }
        if !hasOriginal { return .idle(nil) }
        if AISource.needsSignIn { return .signedOut }
        if status.reading == nil { return .idle(AISource.unavailableReason) }
        return .failed(status.failureDetail)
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

    private func proposal(_ draft: String, readAt: Date, into state: inout ReceiptResultState) -> ReceiptResultState.Phase {
        if shownReading != readAt {
            shownReading = readAt
            placeCandidates = nil
            placeChoice = nil
            planChoice = nil
        }
        let preview = ProposalPreview.make(payload: draft, createdAt: readAt, ledger: ledger, store: store)
        let decoded = try? ExpenseProposal.decode(draft)
        let occurredAt = (try? preview.get())?.occurredAt ?? readAt
        if ledger.isTrip {
            let plans = (try? store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }) ?? []
            state.planRow = .pending(decoded, plans: plans, ledger: ledger, occurredAt: occurredAt, choice: planChoice)
        }
        if let hint = decoded?.place {
            if placeCandidates == nil, placeSearch != readAt { searchPlace(hint, readAt: readAt, occurredAt: occurredAt) }
            state.placeRow = ProposalPlaceRow(hint: hint, candidates: placeCandidates, choice: placeChoice)
        }
        return .expense(preview)
    }

    private func searchPlace(_ hint: PlaceHint, readAt: Date, occurredAt: Date) {
        placeSearch = readAt
        Task { [weak self, ledger, receiptId] in
            let found = await PlaceSearch.search(hint: hint, ledgerId: ledger.id, occurredAt: occurredAt, receiptId: receiptId)
            guard let self, shownReading == readAt, placeCandidates == nil else { return }
            placeCandidates = found
            render()
        }
    }

    private func recognize() {
        guard !readOnly else { return }
        guard !AISource.needsSignIn else { return askSignIn() }
        guard let status = snapshot.status, status.receipt.isUnprocessed else { return }
        if let reason = AISource.unavailableReason { return cannotRead(reason) }
        // Reads as recognizing from the tap; the reading's own running state replaces this once the queue starts it.
        page.state.phase = .recognizing
        withAIConsent { [self] in
            do {
                try queue.start(receipt: status.receipt, note: note.isEmpty ? status.reading?.note ?? "" : note)
            } catch {
                render()
                cannotRead(NetworkFailure.message(error))
            }
        } declined: { [weak self] in
            self?.render()
        }
    }

    private func cannotRead(_ message: String) {
        let alert = UIAlertController(title: String(localized: "Receipt saved but can't be read right now"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Try Later"), style: .cancel))
        alert.addLocalAISettings(from: self)
        present(alert, animated: true)
    }

    private func askSignIn() {
        presentSignIn(.receipt, onSignedIn: { [weak self] in
            self?.render()
            self?.recognize()
        }, onManual: { [weak self] in self?.writeExpense(nil) })
    }

    private func accept() {
        guard let draft = snapshot.status?.reading?.draft, !page.state.busy else { return }
        page.state.busy = true
        Task {
            defer { page.state.busy = false }
            do {
                let proposal = try ExpenseProposal.decode(draft)
                guard try await ExpenseRateCompletion.ensure(currency: proposal.currency, ledgerId: ledger.id, from: self) else { return }
                let place = proposal.place.flatMap { ProposalPlaceRow.chosen(hint: $0, candidates: placeCandidates, choice: placeChoice) }
                try store.acceptReceiptReading(receiptId: receiptId, place: place, plan: planChoice)
            } catch {
                fail(message: NetworkFailure.message(error))
            }
        }
    }

    private func edit() {
        guard let reading = snapshot.status?.reading, let proposal = try? ExpenseProposal.decode(reading.draft ?? "") else { return }
        do {
            let participants = try store.participants(ledgerId: ledger.id)
            var draft = try proposal.draft(ledgerId: ledger.id, participants: participants, now: reading.updatedAt)
            draft.planId = switch planChoice {
            case .plan(let id): id
            case .declined: nil
            case nil: proposal.matchPlan(in: (try? store.writer.read { try LedgerStore.fetchPlans($0, ledgerId: ledger.id) }) ?? [])?.id
            }
            writeExpense(draft)
        } catch {
            fail(message: NetworkFailure.message(error))
        }
    }

    private func writeExpense(_ draft: ExpenseDraft?) {
        ExpenseForm.present(from: self, ledger: ledger, draft: draft, save: { [store, receiptId] draft in
            try store.saveReceiptExpense(draft, receiptId: receiptId)
        })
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
        queue.stop(receiptId)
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
