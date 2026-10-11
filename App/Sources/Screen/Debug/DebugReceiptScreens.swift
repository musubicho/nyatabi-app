import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

@MainActor
final class DebugReceiptScreens: UIViewController {
    private let page = ReceiptResultView()
    private let store: LedgerStore
    private let detail: ExpenseDetail
    private let preview: ProposalPreview
    private let image: UIImage

    init(store: LedgerStore) throws {
        self.store = store
        let (ledger, me) = try store.createLedger(name: "Receipt QA", currency: "JPY", myName: "Alex")
        let draft = ExpenseDraft(ledgerId: ledger.id, merchant: "Sample Cafe", occurredAt: .now, currency: "JPY",
            lines: [LineDraft(name: "Coffee", amountMinor: 450, consumers: [ConsumerDraft(me.id)]),
                    LineDraft(name: "Sandwich", amountMinor: 650, consumers: [ConsumerDraft(me.id)])],
            payments: [PaymentDraft(me.id, amountMinor: 1100)])
        image = UIGraphicsImageRenderer(size: CGSize(width: 360, height: 350)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 360, height: 350))
            let text = "SAMPLE CAFE\n\nReceipt QA\n\nCoffee       JPY 450\nSandwich     JPY 650\n\nTOTAL      JPY 1,100\n\nFICTIONAL SAMPLE"
            (text as NSString).draw(in: CGRect(x: 28, y: 40, width: 304, height: 290), withAttributes: [
                .font: UIFont.monospacedSystemFont(ofSize: 20, weight: .regular), .foregroundColor: UIColor.black,
            ])
        }
        let data = image.jpegData(compressionQuality: 0.9)!
        let longPage = UIGraphicsImageRenderer(size: CGSize(width: 360, height: 1080)).jpegData(withCompressionQuality: 0.9) { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 360, height: 1080))
            let lines = ["SAMPLE MARKET", "Itemized receipt · Page 2", ""]
                + (1...30).map { "Item \($0)                 JPY 100" }
                + ["", "TOTAL                   JPY 3,000", "FICTIONAL SAMPLE"]
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 24, y: 30 + index * 28), withAttributes: [
                    .font: UIFont.monospacedSystemFont(ofSize: 16, weight: .regular), .foregroundColor: UIColor.black,
                ])
            }
        }
        let receipt = try store.saveReceipt(ledgerId: ledger.id, pages: [ReceiptPage(original: data, image: data), ReceiptPage(original: longPage, image: longPage)])
        try store.saveReceiptExpense(draft, receiptId: receipt.id)
        let expenseId = try store.writer.read { try Receipt.fetchOne($0, key: receipt.id)!.expenseId! }
        detail = try store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: expenseId)! }
        preview = try ProposalPreview.make(draft: draft, participants: store.participants(ledgerId: ledger.id), ledger: ledger, store: store)
        super.init(nibName: nil, bundle: nil)
        title = "Scan Receipt"
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "State", menu: UIMenu(children: [
            UIAction(title: "Recognizing") { [weak self] _ in self?.page.state.phase = .recognizing },
            UIAction(title: "Ready") { [weak self] _ in self?.showResult() },
            UIAction(title: "Recorded") { [weak self] _ in self?.showResult(recorded: true) },
            UIAction(title: "Failed") { [weak self] _ in self?.page.state.phase = .failed(nil) },
        ]))
        page.state.image = image
        page.state.phase = .recognizing
        page.onZoom = { [weak self] in
            guard let self else { return }
            let viewer = MediaViewerController.images([image], label: String(localized: "Receipt"))
            viewer.sourceView = { [weak self] _ in self?.page.zoomSource }
            viewer.present(from: self)
        }
        page.onAccept = { [weak self] in self?.showResult(recorded: true) }
        page.onRetry = { [weak self] in self?.page.state.phase = .recognizing }
        page.onOpenExpense = { [weak self] in
            guard let self else { return }
            present(expenseController(), animated: true)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func loadView() { view = page }

    func expenseController() -> UIViewController {
        var sample = detail
        sample.isReadOnly = true
        let controller = UIHostingController(rootView: ExpenseDetailView(store: store, detail: sample))
        controller.title = String(localized: "Expense Details")
        controller.navigationItem.largeTitleDisplayMode = .never
        controller.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak controller] _ in
            controller?.dismiss(animated: true)
        })
        return UINavigationController(rootViewController: controller)
    }

    private func showResult(recorded: Bool = false) {
        page.state.phase = recorded ? .recorded(preview) : .expense(.success(preview))
    }
}
