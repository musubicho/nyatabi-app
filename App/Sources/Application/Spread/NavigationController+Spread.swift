import LedgerDomain
import UIKit

extension NavigationController: UINavigationControllerDelegate, UIGestureRecognizerDelegate {
    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        if spreads { updateSpread(for: size) }
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if spreads { updateSpread(for: view.bounds.size) }
    }

    func updateSpread(for size: CGSize) {
        let wants = SpreadArrangement.isAvailable && size.width > size.height
        guard wants != isSpread else { return }
        var pages = viewControllers.flatMap { ($0 as? SpreadViewController)?.release() ?? [$0] }.filter { $0.spreadRole != .filler }
        if !wants, let sheet = presentedViewController as? NavigationController, sheet.besideCover === self {
            pages += sheet.viewControllers
            sheet.replaceStack([], animated: false)
            sheet.dismiss(animated: false)
        }
        isSpread = wants
        if wants {
            systemPopDelegate = interactivePopGestureRecognizer?.delegate
            interactivePopGestureRecognizer?.delegate = self
        } else {
            interactivePopGestureRecognizer?.delegate = systemPopDelegate
        }
        if wants { showSpreads(of: pages, animated: false) } else { replaceStack(pages, animated: false) }
        setNavigationBarHidden(topViewController is SpreadViewController, animated: false)
    }

    func releaseSpreads(holding pages: [UIViewController]) {
        for case let spread as SpreadViewController in viewControllers where !pages.contains(where: { $0 === spread }) {
            if spread.pages.contains(where: { page in pages.contains { $0 === page } }) { _ = spread.release() }
        }
    }

    func showSpreads(of controllers: [UIViewController], animated: Bool) {
        let layout = layout(controllers)
        replaceStack(layout.stack, animated: animated)
        guard !layout.besideCover.isEmpty else { return }
        Task { @MainActor [weak self] in self?.presentBesideCover(layout.besideCover, animated: false) }
    }

    func spreads(from controllers: [UIViewController]) -> [UIViewController] {
        layout(controllers).stack
    }

    private func layout(_ controllers: [UIViewController]) -> (stack: [UIViewController], besideCover: [UIViewController]) {
        let pages = controllers.flatMap { ($0 as? SpreadViewController)?.release() ?? [$0] }
        let groups = StackPlan.split(pages) { $0.spreadRole }
        guard let top = groups.last, top.kind == .cover, top.left.count > 1 else { return (groups.flatMap(spreadPages), []) }
        return (groups.dropLast().flatMap(spreadPages) + top.left.prefix(1), Array(top.left.dropFirst()))
    }

    private func spreadPages(_ group: SpreadGroup<UIViewController>) -> [UIViewController] {
        switch group.kind {
        case .cover:
            return group.left
        case .home:
            let lists = HomeViewController()
            lists.part = .lists
            return SpreadViewController(kind: .home, left: group.left, right: [lists] + group.right).map { [$0] } ?? group.left + group.right
        case .ledger(let id):
            var left = group.left
            if left.isEmpty, let ledger = (group.right.first as? ChatViewController)?.session.scope.ledger {
                left = [LedgerViewController(ledger: ledger)]
            }
            var right = group.right
            let groupChatIsRoot = !AISource.isEnabled && (right.first as? GroupChatViewController)?.ledger.id == id
            if right.first?.spreadRole != .chat(id), !groupChatIsRoot, let ledger = (left.first as? LedgerViewController)?.ledger {
                right.insert(contentsOf: Self.rightRoot(for: ledger), at: 0)
            }
            return SpreadViewController(kind: group.kind, left: left, right: right).map { [$0] } ?? left + right
        }
    }

    static func rightRoot(for ledger: Ledger) -> [UIViewController] {
        if AISource.isEnabled, let chat = try? ChatViewController(ledger: ledger) { return [chat] }
        let me = AppServices.actorId
        let shared = (try? AppServices.store.writer.read { try LedgerViewController.offersGroupChat($0, ledgerId: ledger.id, me: me) }) ?? false
        return [shared ? GroupChatViewController(ledger: ledger) : AIOffPageController(ledger: ledger)]
    }

    func pushOntoSpread(_ controller: UIViewController, animated: Bool) {
        switch controller.spreadRole {
        case .ledger:
            pushDirectly(spreads(from: [controller]).first ?? controller, animated: animated)
        case .chat(let id):
            guard let ledger = (controller as? ChatViewController)?.session.scope.ledger,
                  let spread = SpreadViewController(kind: .ledger(id), left: [LedgerViewController(ledger: ledger)], right: [controller]) else {
                return pushDirectly(controller, animated: animated)
            }
            pushDirectly(spread, animated: animated)
        case .cover:
            pushDirectly(controller, animated: animated)
        default:
            guard let top = topViewController as? SpreadViewController else { return presentBesideCover([controller], animated: animated) }
            top.route(controller, from: top.left, animated: animated)
        }
    }

    private func presentBesideCover(_ controllers: [UIViewController], animated: Bool) {
        let sheet = NavigationController()
        sheet.besideCover = self
        sheet.replaceStack(controllers, animated: false)
        if let view = topViewController?.view { sheet.sheetPresentationController?.placeBeside(true, in: view) }
        topViewController?.present(sheet, animated: animated)
    }

    func leaveSheet(for controller: UIViewController, animated: Bool) {
        let host = besideCover
        dismiss(animated: animated) { host?.pushViewController(controller, animated: animated) }
    }

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        guard isSpread else { return }
        setNavigationBarHidden(viewController is SpreadViewController, animated: animated)
        transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] context in
            guard context.isCancelled, let self else { return }
            setNavigationBarHidden(topViewController is SpreadViewController, animated: false)
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === interactivePopGestureRecognizer else { return true }
        guard viewControllers.count > 1, transitionCoordinator == nil else { return false }
        if let spread = topViewController as? SpreadViewController, spread.left.viewControllers.count > 1 { return false }
        return true
    }
}

extension UISheetPresentationController {
    func placeBeside(_ beside: Bool, in view: UIView) {
        if #available(iOS 27.0, *) { preferredPlacement = beside ? .leading : .automatic }
        prefersPageSizing = !beside
        widthFollowsPreferredContentSizeWhenEdgeAttached = beside
        guard beside else { return }
        let fold = SpreadArrangement.fold(in: view)?.minX ?? view.bounds.width / 2 - 20
        presentedViewController.preferredContentSize = CGSize(width: fold - view.safeAreaInsets.left - Spacing.l * 2, height: view.bounds.height)
    }
}

extension UINavigationController {
    var rootHome: HomeViewController? {
        viewControllers.first as? HomeViewController ?? (viewControllers.first as? SpreadViewController)?.leftRoot as? HomeViewController
    }

    func isShowing(_ page: UIViewController) -> Bool {
        topViewController === page || (topViewController as? SpreadViewController)?.left.topViewController === page
    }
}
