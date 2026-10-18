import UIKit

final class SpreadViewController: UIViewController, UINavigationControllerDelegate {
    let kind: SpreadGroup<UIViewController>.Kind
    let left = NavigationController()
    let right = NavigationController()
    private let arrangement: UIViewController
    private lazy var back = UIBarButtonItem(image: UIImage(systemName: "chevron.backward"), primaryAction: UIAction { [weak self] _ in
        self?.navigationController?.popViewController(animated: true)
    })

    init?(kind: SpreadGroup<UIViewController>.Kind, left: [UIViewController], right: [UIViewController]) {
        guard let arrangement = SpreadArrangement.make(primary: self.left, secondary: self.right) else { return nil }
        self.kind = kind
        self.arrangement = arrangement
        super.init(nibName: nil, bundle: nil)
        self.left.spread = self
        self.right.spread = self
        self.right.delegate = self
        back.accessibilityLabel = String(localized: "Back")
        load(left: left, right: right)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        addChild(arrangement)
        arrangement.view.frame = view.bounds
        arrangement.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(arrangement.view)
        arrangement.didMove(toParent: self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        keepContentOffTheFold()
    }

    var leftRoot: UIViewController? { left.viewControllers.first }
    var rightRoot: UIViewController? { right.viewControllers.first }

    var pages: [UIViewController] { left.viewControllers + right.viewControllers }

    func release() -> [UIViewController] {
        let pages = pages
        if let home = leftRoot as? HomeViewController {
            home.part = .all
            home.besideChat = false
        }
        (leftRoot as? LedgerViewController)?.besideChat = false
        if leftRoot?.navigationItem.leftBarButtonItem === back { leftRoot?.navigationItem.leftBarButtonItem = nil }
        left.replaceStack([], animated: false)
        right.replaceStack([], animated: false)
        return pages
    }

    private func load(left pages: [UIViewController], right rightPages: [UIViewController]) {
        if let home = pages.first as? HomeViewController {
            home.part = .hero
            home.besideChat = rightPages.last is ChatViewController
        }
        (pages.first as? LedgerViewController)?.besideChat = true
        if case .ledger = kind, let root = pages.first, root.navigationItem.leftBarButtonItem == nil {
            root.navigationItem.leftBarButtonItem = back
        }
        left.replaceStack(pages, animated: false)
        right.replaceStack(rightPages, animated: false)
    }

    func route(_ controller: UIViewController, from source: NavigationController, animated: Bool) {
        switch controller.spreadRole {
        case .ledger(let id) where kind == .ledger(id):
            if let target = (controller as? LedgerViewController)?.journeyTarget, let page = leftRoot as? LedgerViewController {
                left.popToRootPage(animated: animated)
                page.reveal(date: target)
            }
        case .chat(let id) where kind == .ledger(id):
            right.popToRootPage(animated: animated)
        case .rightPage where isRootGroupChat(controller):
            right.popToRootPage(animated: animated)
        case .ledger, .cover, .chat where kind == .home:
            (navigationController as? NavigationController)?.pushViewController(controller, animated: animated)
        case .rightPage, .chat:
            showOnRight(controller, from: source, animated: animated)
        case .page where kind == .home:
            showOnRight(controller, from: source, animated: animated)
        case .page:
            source.pushDirectly(controller, animated: animated)
        case .home, .filler:
            break
        }
    }

    private func isRootGroupChat(_ controller: UIViewController) -> Bool {
        guard let chat = controller as? GroupChatViewController, let root = rightRoot as? GroupChatViewController else { return false }
        return chat.ledger.id == root.ledger.id
    }

    private func showOnRight(_ controller: UIViewController, from source: NavigationController, animated: Bool) {
        if right.topViewController?.showsSameItem(as: controller) == true { return }
        guard source !== right, let root = rightRoot else { return right.pushDirectly(controller, animated: animated) }
        right.replaceStack([root, controller], animated: animated)
    }

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        (leftRoot as? HomeViewController)?.besideChat = viewController is ChatViewController
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        guard viewController === rightRoot, let home = leftRoot as? HomeViewController else { return }
        home.reclaimComposer()
    }

    private func keepContentOffTheFold() {
        let leading = left.view.convert(left.view.bounds, to: view)
        let trailing = right.view.convert(right.view.bounds, to: view)
        guard leading.width > 0, trailing.width > 0 else { return }
        var insets = (leading: CGFloat(0), trailing: CGFloat(0))
        if trailing.minX - leading.maxX < 1 {
            // A fully open Duo lays the two pages edge to edge across its inactive fold; keep each page's content clear of it.
            let fold = SpreadArrangement.fold(in: view) ?? CGRect(x: leading.maxX - 20, y: 0, width: 40, height: view.bounds.height)
            insets = (max(0, leading.maxX - fold.minX), max(0, fold.maxX - trailing.minX))
        }
        if left.additionalSafeAreaInsets.right != insets.leading { left.additionalSafeAreaInsets.right = insets.leading }
        if right.additionalSafeAreaInsets.left != insets.trailing { right.additionalSafeAreaInsets.left = insets.trailing }
    }
}
