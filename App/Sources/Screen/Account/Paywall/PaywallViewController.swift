import StoreKit
import UIKit

final class PaywallViewController: UINavigationController {
    private let context: PaywallContext
    private let state: PaywallState
    private let onDismiss: ((Bool) -> Void)?
    private let onFinish: () -> Void
    private let model = BillingModel.shared
    private let account = AccountModel.shared
    #if DEBUG
    var preview: PaywallPreview?
    #endif

    init(context: PaywallContext, state: PaywallState = PaywallState(), onDismiss: ((Bool) -> Void)? = nil, onFinish: @escaping () -> Void = {}) {
        self.context = context
        self.state = state
        self.onDismiss = onDismiss
        self.onFinish = onFinish
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        sheetPresentationController?.prefersGrabberVisible = true
        #if DEBUG
        state.stamped = preview?.stamped
        state.notice = preview?.notice
        #endif
        setViewControllers([page(context.page, context: context)], animated: false)
        Task {
            model.start()
            await model.loadProducts()
            if account.isSignedIn { await model.refresh() }
        }
    }

    override func updateProperties() {
        super.updateProperties()
        isModalInPresentation = model.purchasing || state.stamped != nil
    }

    private func page(_ page: PaywallPage, context: PaywallContext?) -> UIViewController {
        let controller = PaywallPageViewController(page: page, context: context, state: state,
                                        onCrossSell: { [weak self] in self?.crossSell(from: page) },
                                        onBuy: { [weak self] in self?.buy($0, on: page) },
                                        onRestore: { [weak self] in self?.restore() },
                                        onLedgerDone: { [weak self] in self?.finish(unlocked: true) })
        #if DEBUG
        controller.preview = preview
        #endif
        let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.finish(unlocked: false) })
        close.accessibilityIdentifier = "pro-close"
        controller.navigationItem.rightBarButtonItem = close
        return controller
    }

    private func crossSell(from page: PaywallPage) {
        guard let target = page.crossSell(lobeHub: AISource.current == .lobehub) else { return }
        if target == context.page, viewControllers.count > 1 {
            popViewController(animated: true)
        } else {
            pushViewController(self.page(target, context: nil), animated: true)
        }
    }

    private func finish(unlocked: Bool) {
        if let onDismiss { return onDismiss(unlocked) }
        dismiss(animated: true) { [onFinish] in if unlocked { onFinish() } }
    }

    private func restore() {
        state.notice = nil
        state.restoring = true
        Task {
            await model.restore()
            state.restoring = false
            state.notice = model.message.map { PaywallNotice(text: $0, isError: true) }
                ?? PaywallNotice(text: account.isSignedIn ? String(localized: "Purchases restored.")
                                 : String(localized: "App purchases restored. Sign in to restore AI points."), isError: false)
        }
    }

    private func buy(_ product: Product, on page: PaywallPage) {
        state.notice = nil
        guard account.isSignedIn || product.id == BillingModel.localProductId else {
            topViewController?.presentSignIn(.purchase, onManual: nil) { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    await self.model.refresh()
                    guard self.viewIfLoaded?.window != nil, self.model.stillWanted(product.id) else { return }
                    self.buy(product, on: page)
                }
            }
            return
        }
        Task {
            switch await model.purchase(product) {
            case .purchased(skipped: true):
                finish(unlocked: BillingModel.appProductIds.contains(product.id) && model.isPro && context.unlocks(page))
                Toast.show(String(localized: "TestFlight purchase verified"),
                           detail: String(localized: "AI points and online quotas are unchanged."))
            case .purchased:
                if BillingModel.appProductIds.contains(product.id), model.hasSubscription {
                    Toast.show(String(localized: "Lifetime Pro unlocked"),
                               detail: String(localized: "Your subscription still renews. Cancel it in Settings if you don't need recurring points."))
                }
                state.stamped = page
                try? await Task.sleep(for: .seconds(1.1))
                finish(unlocked: context.unlocks(page))
            case .paidNotRecorded:
                state.notice = PaywallNotice(text: product.id == BillingModel.lifetimeProductId
                                            ? String(localized: "Local App features are unlocked. AI points will be added once Nyatabi is reachable.")
                                            : String(localized: "Payment received. It will be added once Nyatabi is reachable."), isError: false, blocksBuying: true)
            case .pending:
                state.notice = PaywallNotice(text: String(localized: "Waiting for approval. It arrives once approved."), isError: false)
            case .cancelled:
                break
            case .failed(let message):
                state.notice = PaywallNotice(text: message, isError: true)
            }
        }
    }
}
