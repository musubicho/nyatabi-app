import StoreKit
import SwiftUI

struct PaywallPageView: View {
    var page: PaywallPage
    var context: PaywallContext?
    var stamped: Bool
    var notice: PaywallNotice?
    var restoring: Bool
    var onCrossSell: () -> Void
    var onBuy: (Product) -> Void
    var onRestore: () -> Void
    var onLedgerDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var model = BillingModel.shared
    @State private var account = AccountModel.shared
    @State private var yearly = true
    @State private var managesSubscription = false

    #if DEBUG
    var preview: PaywallPreview?
    private var isSignedIn: Bool { preview?.signedIn ?? account.isSignedIn }
    private var isPro: Bool { preview?.pro ?? model.isPro }
    private var productsFailed: Bool { preview?.offline ?? model.productsFailed }
    private var products: [String: Product] { preview?.offline == true ? [:] : model.products }
    #else
    private var isSignedIn: Bool { account.isSignedIn }
    private var isPro: Bool { model.isPro }
    private var productsFailed: Bool { model.productsFailed }
    private var products: [String: Product] { model.products }
    #endif

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.l) {
                if let context { PaywallContextCard(context: context) }
                ticket.overlay(alignment: .topTrailing) {
                    if stamped { PaywallStamp(text: page == .pro ? String(localized: "Pro active") : String(localized: "Credits added")) }
                }
                if page == .pro { if isPro { activePro } else { plans } }
                if page == .chat, let debt = model.status?.chatDebt, debt > 0 {
                    Text("This purchase first covers earlier overage of \(debt.formatted(.percent))").font(.footnote).foregroundStyle(.secondary)
                }
                if context == .ledgerLimit { PaywallLedgerList(onDone: onLedgerDone) }
                if let target = page.crossSell(lobeHub: AISource.current == .lobehub) { CrossSellLink(target: target, action: onCrossSell) }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.top, Spacing.s)
            .padding(.bottom, Spacing.xl)
        }
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .safeAreaBar(edge: .bottom) {
            if !(page == .pro && isPro) {
                PaywallBar(title: buttonTitle, busy: model.purchasing || restoring, enabled: product != nil && notice?.blocksBuying != true, terms: terms,
                           notice: shownNotice, onRetry: productsFailed ? { Task { await model.loadProducts() } } : nil, onRestore: onRestore) {
                    if let product { onBuy(product) }
                }
            }
        }
        .background(Color.pageBackground)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .close) { dismiss() }
                    .buttonBorderShape(.circle)
                    .accessibilityIdentifier("pro-close")
            }
        }
        .manageSubscriptionsSheet(isPresented: $managesSubscription)
    }

    @ViewBuilder private var ticket: some View {
        switch page {
        case .pro:
            ProTicketView(title: String(localized: "Next trip,\nlet's go together"), subtitle: String(localized: "Let Musubi keep you company on every trip"))
        case .chat:
            ProTicketView(title: "½", unit: String(localized: "month of Pro chat AI"), subtitle: String(localized: "Buy once, use as needed"), kind: .chat,
                          balance: isSignedIn ? model.status?.chatCredits ?? 0 : nil)
        case .images:
            ProTicketView(title: "100", unit: String(localized: "recognitions"), subtitle: String(localized: "Buy once, use as needed"), kind: .images,
                          balance: isSignedIn ? model.status?.imageCredits ?? 0 : nil)
        }
    }

    private var plans: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            stub(yearly: true)
            stub(yearly: false)
        }
        .buttonStyle(.plain)
        .padding(.top, Spacing.m)
    }

    private func stub(yearly isYearly: Bool) -> some View {
        Button { yearly = isYearly } label: {
            if let product = products[isYearly ? BillingModel.yearlyProductId : BillingModel.monthlyProductId] {
                PlanStub(product: product, isSelected: yearly == isYearly)
            } else {
                PlanStub(yearly: isYearly, price: "¥000.00", perMonth: "¥00.00", isSelected: yearly == isYearly).redacted(reason: .placeholder)
            }
        }
        .accessibilityIdentifier(isYearly ? "paywall-yearly" : "paywall-monthly")
    }

    private var activePro: some View {
        VStack(spacing: Spacing.s) {
            Text("Nyatabi Pro is active").font(.headline)
            if let date = model.status?.proExpiresAt {
                Text("Renews or ends on \(date.formatted(date: .abbreviated, time: .omitted))").font(.footnote).foregroundStyle(.secondary)
            }
            Button("Manage Subscription") { managesSubscription = true }
                .buttonStyle(.bordered).buttonBorderShape(.capsule)
        }
        .frame(maxWidth: .infinity)
        .padding(Spacing.l)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private var shownNotice: PaywallNotice? {
        if let notice { return notice }
        if let message = model.message { return PaywallNotice(text: message, isError: true) }
        return productsFailed ? PaywallNotice(text: String(localized: "Can't reach the App Store right now."), isError: true) : nil
    }

    private var product: Product? {
        switch page {
        case .pro: products[yearly ? BillingModel.yearlyProductId : BillingModel.monthlyProductId]
        case .images: products[BillingModel.creditProductId]
        case .chat: products[BillingModel.chatCreditProductId]
        }
    }

    private var title: LocalizedStringKey {
        switch page {
        case .pro: "Nyatabi Pro"
        case .images: "Buy More Recognitions"
        case .chat: "Buy More Chat AI"
        }
    }

    private var buttonTitle: String {
        if !isSignedIn { return page == .pro ? String(localized: "Sign In and Subscribe") : String(localized: "Sign In and Buy") }
        guard let price = product?.displayPrice else {
            return page == .pro ? (yearly ? String(localized: "Subscribe Yearly") : String(localized: "Subscribe Monthly")) : String(localized: "Buy")
        }
        switch page {
        case .pro: return yearly ? String(localized: "Subscribe Yearly · \(price)") : String(localized: "Subscribe Monthly · \(price)")
        case .images: return String(localized: "Buy 100 · \(price)")
        case .chat: return String(localized: "Buy · \(price)")
        }
    }

    private var terms: String? {
        guard page == .pro, let price = product?.displayPrice else { return nil }
        return yearly
            ? String(localized: "\(price) per year, renews automatically. Cancel anytime in Settings › Apple Account › Subscriptions. Renewal is charged within 24 hours before the period ends.")
            : String(localized: "\(price) per month, renews automatically. Cancel anytime in Settings › Apple Account › Subscriptions. Renewal is charged within 24 hours before the period ends.")
    }
}
