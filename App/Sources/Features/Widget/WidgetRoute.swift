import GRDB
import LedgerDomain
import UIKit

@MainActor enum WidgetRoute {
    static func open(_ url: URL, in navigation: UINavigationController?) -> Bool {
        guard let link = WidgetLink(url: url) else { return false }
        open(link, in: navigation)
        return true
    }

    static func runPending(in navigation: UINavigationController?) {
        guard let link = WidgetStore.takePending() else { return }
        open(link, in: navigation)
    }

    static func open(_ link: WidgetLink, in navigation: UINavigationController?) {
        guard let navigation, let home = navigation.rootHome else { return }
        home.loadViewIfNeeded()
        navigation.presentedViewController?.dismiss(animated: false)
        guard link.action != .pro else {
            navigation.present(PaywallViewController(context: .widgets), animated: true)
            return
        }
        guard link.action != .outing, link.action != .outingStop else { return OutingIntentHandler.open(link.action == .outing, in: navigation) }
        guard link.action != .home, let ledger = ledger(link.ledgerId, home: home) else {
            navigation.popToRootViewController(animated: false)
            return
        }
        if LedgerAccess.shared.isLocked(ledger.id) {
            Task {
                guard await LedgerAccess.shared.require([ledger.id]) else { return }
                open(link, in: navigation)
            }
            return
        }
        UserDefaults.standard.set(ledger.id.description, forKey: "lastOpenedLedger")
        switch link.action {
        case .expense:
            navigation.popToRootViewController(animated: false)
            home.writeManually(in: ledger)
        case .scan:
            navigation.popToRootViewController(animated: false)
            home.scan(ledger, source: .camera)
        case .settle:
            navigation.setViewControllers([home, LedgerViewController(ledger: ledger, opensSettlement: true)], animated: false)
        case .chat:
            let controller = show(ledger, home: home, in: navigation)
            controller.openChat()
        case .plan:
            let controller = show(ledger, home: home, in: navigation)
            guard let planId = link.planId,
                  let plan = try? AppServices.store.writer.read({ try Plan.fetchOne($0, key: planId.description) }),
                  plan.ledgerId == ledger.id, plan.deletedAt == nil else { return }
            Task { @MainActor in PlanForm.present(from: controller, ledger: ledger, plan: plan, date: nil) }
        case .edit:
            let controller = show(ledger, home: home, in: navigation)
            guard let expenseId = link.expenseId else { return }
            controller.editExpense(id: expenseId)
        case .stats:
            let controller = show(ledger, home: home, in: navigation)
            controller.loadViewIfNeeded()
            controller.openStats()
        case .open, .home, .pro, .outing, .outingStop:
            show(ledger, home: home, in: navigation)
        }
    }

    @discardableResult
    private static func show(_ ledger: Ledger, home: HomeViewController, in navigation: UINavigationController) -> LedgerViewController {
        let controller = LedgerViewController(ledger: ledger)
        navigation.setViewControllers([home, controller], animated: false)
        controller.loadViewIfNeeded()
        return controller
    }

    private static func ledger(_ id: EntityID?, home: HomeViewController) -> Ledger? {
        guard let id else { return home.target?.ledger }
        guard let ledger = try? AppServices.store.writer.read({ try Ledger.fetchOne($0, key: id.description) }),
              ledger.deletedAt == nil else { return home.target?.ledger }
        return ledger
    }
}
