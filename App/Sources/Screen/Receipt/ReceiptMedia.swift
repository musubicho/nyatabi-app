import LedgerPersistence
import UIKit

@MainActor
enum ReceiptMedia {
    static func header(_ receipt: Receipt) -> MediaHeader {
        MediaHeader(leading: .symbol("receipt", color: .accent), title: String(localized: "Receipt"),
                    subtitle: receipt.createdAt.formatted(date: .abbreviated, time: .shortened))
    }

    static func viewer(pages: [UIImage], receipt: Receipt, index: Int = 0, onOpenExpense: (() -> Void)?) -> MediaViewerController {
        let header = header(receipt)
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
