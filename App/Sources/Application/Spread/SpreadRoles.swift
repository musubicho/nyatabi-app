import UIKit

@MainActor
protocol SpreadPlaced: UIViewController {
    var spreadPlacement: SpreadRole { get }
}

extension UIViewController {
    var spreadRole: SpreadRole { (self as? SpreadPlaced)?.spreadPlacement ?? .page }
}

extension UIViewController {
    func showsSameItem(as other: UIViewController) -> Bool {
        switch (self, other) {
        case let (shown as ExpenseDetailViewController, next as ExpenseDetailViewController): shown.expenseId == next.expenseId
        case let (shown as ReceiptResultViewController, next as ReceiptResultViewController): shown.receiptId == next.receiptId
        case let (shown as GroupChatViewController, next as GroupChatViewController): shown.ledger.id == next.ledger.id
        default: false
        }
    }
}

extension SpreadRole {
    var fillsSpread: Bool {
        switch self {
        case .ledger, .cover, .chat: true
        default: false
        }
    }
}

extension HomeViewController: SpreadPlaced {
    var spreadPlacement: SpreadRole { part == .lists ? .filler : .home }
}

extension LedgerViewController: SpreadPlaced {
    var spreadPlacement: SpreadRole { pastOnly ? .page : .ledger(ledger.id) }
}

extension ChatViewController: SpreadPlaced {
    var spreadPlacement: SpreadRole { session.scope.ledger.map { .chat($0.id) } ?? .page }
}

extension ExpenseDetailViewController: SpreadPlaced {
    var spreadPlacement: SpreadRole { .rightPage }
}

extension ReceiptResultViewController: SpreadPlaced {
    var spreadPlacement: SpreadRole { .rightPage }
}

extension GroupChatViewController: SpreadPlaced {
    var spreadPlacement: SpreadRole { .rightPage }
}

extension JourneyMapViewController: SpreadPlaced {
    var spreadPlacement: SpreadRole { .cover }
}

extension LedgerMapViewController: SpreadPlaced {
    var spreadPlacement: SpreadRole { .cover }
}

extension PlanRouteMapViewController: SpreadPlaced {
    var spreadPlacement: SpreadRole { .cover }
}

extension GroupPlaceMapViewController: SpreadPlaced {
    var spreadPlacement: SpreadRole { .cover }
}
