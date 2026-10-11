import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor
enum ReceiptMedia {
    static func header(_ receipt: Receipt, store: LedgerStore? = nil) -> MediaHeader {
        let fallback = MediaHeader(leading: .symbol("receipt", color: .accent), title: String(localized: "Receipt"),
                                   subtitle: receipt.createdAt.formatted(date: .abbreviated, time: .shortened))
        guard let store, let expenseId = receipt.expenseId, let draft = try? store.editableExpense(id: expenseId).draft else { return fallback }
        let names = Dictionary(((try? store.participants(ledgerId: draft.ledgerId)) ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { $1 })
        let payers = draft.payments.compactMap { names[$0.participantId] }
        let paid = payers.isEmpty ? nil : String(localized: "paid by \(payers.joined(separator: ", "))")
        let subtitle = [draft.occurredAt.formatted(date: .abbreviated, time: .omitted), Money(minor: draft.totalMinor, currency: draft.currency).formatted, paid]
        return MediaHeader(leading: .symbol("receipt", color: .accent), title: draft.merchant.isEmpty ? fallback.title : draft.merchant,
                           subtitle: subtitle.compactMap { $0 }.joined(separator: " · "))
    }

    static func viewer(pages: [UIImage], receipt: Receipt, store: LedgerStore? = nil, index: Int = 0, onOpenExpense: (() -> Void)?) -> MediaViewerController {
        let header = header(receipt, store: store)
        let items = pages.enumerated().map { MediaItem(id: "receipt-\(receipt.id.description)-\($0.offset)", label: String(localized: "Receipt"), header: header,
                                                       content: .image(.ready($0.element))) }
        let viewer = MediaViewerController(items: items, index: index)
        if receipt.expenseId != nil, let onOpenExpense {
            viewer.primaryAction = (String(localized: "Open Expense"), { [weak viewer] _ in
                guard let viewer else { return onOpenExpense() }
                viewer.closeViewer(then: onOpenExpense)
            })
        }
        return viewer
    }

    static func placeholder(_ receipt: Receipt) -> UIImage? {
        receipt.thumbhash.flatMap(ThumbHashImage.image)
    }
}
