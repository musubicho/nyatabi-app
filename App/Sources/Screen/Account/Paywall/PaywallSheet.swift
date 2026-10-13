import StoreKit
import SwiftUI

private enum PaywallRoute: Hashable { case page(PaywallPage), signIn }

struct PaywallSheet: View {
    var context: PaywallContext
    var onFinish: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var model = BillingModel.shared
    @State private var account = AccountModel.shared
    @State private var path: [PaywallRoute] = []
    @State private var stamped: PaywallPage?
    @State private var notice: PaywallNotice?
    @State private var waiting: (product: Product, page: PaywallPage)?
    @State private var finished = false
    @State private var restoring = false
    #if DEBUG
    var preview: PaywallPreview?
    #endif

    var body: some View {
        NavigationStack(path: $path) {
            page(context.page, context: context)
                .navigationDestination(for: PaywallRoute.self) { route in
                    switch route {
                    case .page(let page): self.page(page, context: nil)
                    case .signIn: PaywallSignIn()
                    }
                }
        }
        #if DEBUG
        .onAppear {
            guard let preview else { return }
            stamped = preview.stamped
            notice = preview.notice
        }
        #endif
        .onDisappear { if finished { onFinish() } }
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(model.purchasing || stamped != nil)
        .task {
            model.start()
            await model.loadProducts()
            if account.isSignedIn { await model.refresh() }
        }
        .onChange(of: account.isSignedIn) { _, signedIn in
            guard signedIn, let waiting else { return }
            self.waiting = nil
            path.removeAll { $0 == .signIn }
            Task {
                await model.refresh()
                guard model.stillWanted(waiting.product.id) else { return }
                buy(waiting.product, on: waiting.page)
            }
        }
    }

    private func page(_ page: PaywallPage, context: PaywallContext?) -> some View {
        var view = PaywallPageView(page: page, context: context, stamped: stamped == page, notice: notice, restoring: restoring,
                                   onCrossSell: { crossSell(from: page) },
                                   onBuy: { buy($0, on: page) },
                                   onRestore: restore,
                                   onLedgerDone: { finish(unlocked: true) })
        #if DEBUG
        view.preview = preview
        #endif
        return view
    }

    private func crossSell(from page: PaywallPage) {
        guard let target = page.crossSell(lobeHub: AISource.current == .lobehub) else { return }
        if target == context.page, !path.isEmpty { path.removeLast() } else { path.append(.page(target)) }
    }

    private func finish(unlocked: Bool) {
        finished = unlocked
        dismiss()
    }

    private func restore() {
        notice = nil
        restoring = true
        Task {
            await model.restore()
            restoring = false
            notice = model.message.map { PaywallNotice(text: $0, isError: true) }
                ?? PaywallNotice(text: account.isSignedIn ? String(localized: "Purchases restored.")
                                 : String(localized: "App purchases restored. Sign in to restore AI points."), isError: false)
        }
    }

    private func buy(_ product: Product, on page: PaywallPage) {
        notice = nil
        guard account.isSignedIn || product.id == BillingModel.localProductId else {
            waiting = (product, page)
            path.append(.signIn)
            return
        }
        Task {
            switch await model.purchase(product) {
            case .purchased(skipped: true):
                dismiss()
                Toast.show(String(localized: "TestFlight test purchase"),
                           detail: String(localized: "This account isn't on the test purchase allowlist. No benefits were added."))
            case .purchased:
                if BillingModel.appProductIds.contains(product.id), model.hasSubscription {
                    Toast.show(String(localized: "Lifetime Pro unlocked"),
                               detail: String(localized: "Your subscription still renews. Cancel it in Settings if you don't need monthly points."))
                }
                stamped = page
                try? await Task.sleep(for: .seconds(1.1))
                finish(unlocked: context.unlocks(page))
            case .paidNotRecorded:
                notice = PaywallNotice(text: product.id == BillingModel.lifetimeProductId
                                      ? String(localized: "Local App features are unlocked. AI points will be added once Nyatabi is reachable.")
                                      : String(localized: "Payment received. It will be added once Nyatabi is reachable."), isError: false, blocksBuying: true)
            case .pending:
                notice = PaywallNotice(text: String(localized: "Waiting for approval. It arrives once approved."), isError: false)
            case .cancelled:
                break
            case .failed(let message):
                notice = PaywallNotice(text: message, isError: true)
            }
        }
    }
}
