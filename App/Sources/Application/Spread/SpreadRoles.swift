import UIKit

@MainActor
protocol SpreadPlaced: UIViewController {
    var spreadPlacement: SpreadRole { get }
}

extension UIViewController {
    var spreadRole: SpreadRole { (self as? SpreadPlaced)?.spreadPlacement ?? .page }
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
