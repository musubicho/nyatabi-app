import LedgerDomain
import LedgerPersistence
import Observation
import SwiftUI
import UIKit

struct ExpenseFormEntry: Encodable, Equatable {
    struct Treat: Encodable, Equatable {
        var by: String
        var treated: [String]

        enum CodingKeys: String, CodingKey {
            case by
            case treated = "for"
        }
    }

    var currency: String?
    var payer: String?
    var consumers: [String]?
    var guests: [String] = []
    var treat: Treat?
    var category: String?
    var note: String?
}

@MainActor
@Observable
final class ExpenseFormScan {
    typealias Fill = @MainActor (_ form: Data, _ pages: [Data], _ ledgerId: EntityID) async throws -> ReceiptReadingResult

    enum Phase: Equatable { case idle, reading, filled, failed(String) }

    private(set) var phase = Phase.idle
    private(set) var draft: ExpenseDraft
    private(set) var revision = 0
    @ObservationIgnored weak var presenter: UIViewController?
    @ObservationIgnored private let ledger: Ledger
    @ObservationIgnored private let plans: [Plan]
    @ObservationIgnored private let store: LedgerStore
    @ObservationIgnored private let fill: Fill
    @ObservationIgnored private var entry = ExpenseFormEntry()
    @ObservationIgnored private var captured: [ReceiptPage] = []
    @ObservationIgnored private var attached: [ReceiptPage]?
    @ObservationIgnored private var place: PlaceHint?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(ledger: Ledger, draft: ExpenseDraft, plans: [Plan], store: LedgerStore = AppServices.store, fill: @escaping Fill = ReceiptReader.fill) {
        self.ledger = ledger
        self.draft = draft
        self.plans = plans
        self.store = store
        self.fill = fill
    }

    func start(_ entry: ExpenseFormEntry) {
        self.entry = entry
        capture()
    }

    func capture() {
        guard let presenter else { return }
        guard !AISource.needsSignIn else {
            return presenter.presentSignIn(.form, onManual: nil, onSignedIn: { [weak self] in self?.capture() })
        }
        if let reason = AISource.unavailableReason {
            let alert = UIAlertController(title: String(localized: "Can't read receipts right now"), message: reason, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
            alert.addLocalAISettings(from: presenter)
            return presenter.present(alert, animated: true)
        }
        presenter.present(CaptureCameraViewController(mode: .receipt, limit: ReceiptPage.limit) { [weak self] shots in
            guard let self else { return }
            do { read(try LedgerViewController.receiptPages(shots)) }
            catch { phase = .failed(NetworkFailure.message(error)) }
        }, animated: true)
    }

    func retry() {
        read(captured)
    }

    func read(_ pages: [ReceiptPage]) {
        guard !pages.isEmpty else { return capture() }
        captured = pages
        task?.cancel()
        phase = .reading
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await fill(try JSONEncoder().encode(entry), pages.map(\.image), ledger.id)
                try Task.checkCancellation()
                guard let payload = result.payload else {
                    phase = .failed(result.reply.isEmpty ? String(localized: "Couldn't read this receipt") : result.reply)
                    return
                }
                let proposal = try ExpenseProposal.decode(payload)
                var filled = try proposal.draft(ledgerId: ledger.id, participants: try store.participants(ledgerId: ledger.id), now: draft.occurredAt)
                filled.planId = proposal.matchPlan(in: plans)?.id
                attached = pages
                place = proposal.place
                draft = filled
                revision += 1
                phase = .filled
            } catch is CancellationError {
                phase = attached == nil ? .idle : .filled
            } catch {
                phase = .failed(NetworkFailure.message(error))
            }
        }
    }

    func cancel() {
        task?.cancel()
    }

    func finish() async {
        await task?.value
    }

    func save(_ draft: ExpenseDraft) throws -> Bool {
        guard let attached else { return false }
        let receipt = try store.saveReceipt(ledgerId: ledger.id, pages: attached)
        do {
            try store.saveReceiptExpense(draft, receiptId: receipt.id, place: place)
        } catch {
            try? store.dismissReceipt(id: receipt.id)
            throw error
        }
        return true
    }

    func view() {
        let images = (attached ?? []).compactMap { UIImage(data: $0.image) }
        guard !images.isEmpty else { return }
        guard let presenter else { return }
        MediaViewerController.images(images, label: String(localized: "Receipt")).present(from: presenter)
    }
}

struct ExpenseFormScanBar: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.s) {
                MusubiIcon(symbol: "doc.viewfinder", size: 20, monochrome: true)
                Text("Scan Receipt")
            }
        }
        .buttonStyle(.glass)
        .accessibilityIdentifier("expense-scan-receipt")
        .padding(.bottom, Spacing.s)
    }
}

struct ExpenseFormScanCard: View {
    var scan: ExpenseFormScan

    var body: some View {
        switch scan.phase {
        case .idle:
            EmptyView()
        case .reading:
            row(String(localized: "Reading the receipt…"), tint: Color(uiColor: .secondaryLabel)) { ProgressView() } actions: { EmptyView() }
                .accessibilityIdentifier("expense-scan-reading")
        case .filled:
            row(String(localized: "Filled in from the receipt"), tint: .matcha) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.matcha)
            } actions: {
                Button("View") { scan.view() }.buttonStyle(.capsule(.neutral)).accessibilityIdentifier("expense-scan-view")
                Button("Retake") { scan.capture() }.buttonStyle(.capsule(.neutral)).accessibilityIdentifier("expense-scan-retake")
            }
            .accessibilityIdentifier("expense-scan-filled")
        case .failed(let reason):
            row(reason, tint: .orange) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
            } actions: {
                Button("Retake") { scan.capture() }.buttonStyle(.capsule(.neutral)).accessibilityIdentifier("expense-scan-retake")
                Button("Retry") { scan.retry() }.buttonStyle(.capsule(.primary)).accessibilityIdentifier("expense-scan-retry")
            }
            .accessibilityIdentifier("expense-scan-failed")
        }
    }

    private func row(_ title: String, tint: Color, @ViewBuilder glyph: () -> some View, @ViewBuilder actions: () -> some View) -> some View {
        HStack(spacing: Spacing.s) {
            glyph()
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color(uiColor: .label)).frame(maxWidth: .infinity, alignment: .leading)
            actions()
        }
        .controlSize(.small)
        .padding(Spacing.m)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}
