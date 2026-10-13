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
    @State private var plan = ProPlan.yearly
    @State private var pack = PointPack.large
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
    private var lifetime: Bool { model.ownsApp }
    private var offered: [ProPlan] {
        ProPlan.offered(subscribed: model.hasSubscription, lifetime: lifetime)
            .filter { context != .placeSearch || $0 == .monthly || $0 == .yearly }
    }
    private var chosenPlan: ProPlan { offered.contains(plan) ? plan : offered.first ?? plan }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.l) {
                if let context { PaywallContextCard(context: context) }
                ticket.overlay(alignment: .topTrailing) {
                    if stamped { PaywallStamp(text: page == .pro ? String(localized: "Pro active") : String(localized: "Points added")) }
                }
                if page == .pro {
                    if isPro {
                        ActiveProStub(expiresAt: model.status?.proExpiresAt, lifetime: lifetime, subscribed: model.hasSubscription) {
                            managesSubscription = true
                        }
                        .padding(.top, Spacing.m)
                    }
                    if !offered.isEmpty { plans }
                }
                if page == .points { packs }
                if context == .ledgerLimit { PaywallLedgerList(onDone: onLedgerDone) }
                if let target = page.crossSell(lobeHub: AISource.current == .lobehub) { CrossSellLink(target: target, action: onCrossSell) }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.top, Spacing.s)
            .padding(.bottom, Spacing.xl)
        }
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .safeAreaBar(edge: .bottom) {
            if !(page == .pro && offered.isEmpty) {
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
        case .points:
            ProTicketView(title: pack.points.formatted(), unit: String(localized: "AI points"), subtitle: String(localized: "Buy once, use as needed"), kind: .points,
                          balance: isSignedIn ? model.status?.points.available ?? 0 : nil)
        }
    }

    private var plans: some View {
        VStack(spacing: Spacing.l) {
            if offered.contains(.yearly) {
                HStack(alignment: .top, spacing: Spacing.m) {
                    choice(.yearly)
                    choice(.monthly)
                }
            }
            if offered.contains(.local) { choice(.local) }
            if offered.contains(.lifetime) { choice(.lifetime) }
        }
        .buttonStyle(.plain)
        .padding(.top, Spacing.m)
    }

    private func choice(_ option: ProPlan) -> some View {
        Button { plan = option } label: {
            let product = products[option.productId]
            ChoiceStub(plan: option, product: product, isSelected: chosenPlan == option).redacted(reason: product == nil ? .placeholder : [])
        }
        .accessibilityIdentifier("paywall-\(option)")
    }

    private var packs: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            ForEach(PointPack.allCases, id: \.self) { option in
                Button { pack = option } label: {
                    let product = products[option.productId]
                    ChoiceStub(pack: option, product: product, isSelected: pack == option).redacted(reason: product == nil ? .placeholder : [])
                }
                .accessibilityIdentifier("paywall-pack-\(option.points)")
            }
        }
        .buttonStyle(.plain)
        .padding(.top, Spacing.m)
    }

    private var shownNotice: PaywallNotice? {
        if let notice { return notice }
        if let message = model.message { return PaywallNotice(text: message, isError: true) }
        return productsFailed ? PaywallNotice(text: String(localized: "Can't reach the App Store right now."), isError: true) : nil
    }

    private var product: Product? {
        switch page {
        case .pro: products[chosenPlan.productId]
        case .points: products[pack.productId]
        }
    }

    private var title: LocalizedStringKey {
        switch page {
        case .pro: "Nyatabi Pro"
        case .points: "Buy AI Points"
        }
    }

    private var buttonTitle: String {
        let subscribing = page == .pro && (chosenPlan == .monthly || chosenPlan == .yearly)
        if !isSignedIn && product?.id != BillingModel.localProductId {
            return subscribing ? String(localized: "Sign In and Subscribe") : String(localized: "Sign In and Buy")
        }
        let price = product?.displayPrice
        switch (page, chosenPlan, price) {
        case (.points, _, let price?): return String(localized: "Buy \(pack.points) Points · \(price)")
        case (.points, _, nil): return String(localized: "Buy")
        case (.pro, .yearly, let price?): return String(localized: "Subscribe Yearly · \(price)")
        case (.pro, .yearly, nil): return String(localized: "Subscribe Yearly")
        case (.pro, .monthly, let price?): return String(localized: "Subscribe Monthly · \(price)")
        case (.pro, .monthly, nil): return String(localized: "Subscribe Monthly")
        case (.pro, .local, let price?): return String(localized: "Buy App Lifetime · \(price)")
        case (.pro, .local, nil): return String(localized: "Buy App Lifetime")
        case (.pro, .lifetime, let price?): return String(localized: "Buy App + AI Bundle · \(price)")
        case (.pro, .lifetime, nil): return String(localized: "Buy App + AI Bundle")
        }
    }

    private var terms: String? {
        guard page == .pro, let price = product?.displayPrice else { return nil }
        switch chosenPlan {
        case .yearly:
            return String(localized: "\(price) per year, renews automatically. Cancel anytime in Settings › Apple Account › Subscriptions. Renewal is charged within 24 hours before the period ends.")
        case .monthly:
            return String(localized: "\(price) per month, renews automatically. Cancel anytime in Settings › Apple Account › Subscriptions. Renewal is charged within 24 hours before the period ends.")
        case .local:
            return String(localized: "\(price) once. Unlocks local Pro features permanently without a Nyatabi account. No AI points or additional online service quotas. An existing subscription keeps renewing.")
        case .lifetime:
            return String(localized: "\(price) once. Unlocks local Pro features permanently and adds 10,000 AI points once. No monthly points or additional online service quotas. An existing subscription keeps renewing.")
        }
    }
}
