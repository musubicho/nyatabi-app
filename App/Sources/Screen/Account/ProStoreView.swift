import StoreKit
import SwiftUI

struct ProStoreView: View {
    enum Purchase: Hashable { case pro, credits, chat }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var account = AccountModel.shared
    @State private var model = BillingModel.shared
    @State var purchase: Purchase = .pro
    var onFinish: () -> Void = {}

    var body: some View {
        NavigationStack {
            content
                .background(Color.pageBackground)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .close) { dismiss() }
                            .buttonBorderShape(.circle)
                            .accessibilityIdentifier("pro-close")
                    }
                }
        }
        .inAppPurchaseOptions { _ in
            guard let token = model.status?.appAccountToken else { return [] }
            return [.appAccountToken(token)]
        }
        .onInAppPurchaseCompletion { product, result in
            if case .success(.success(let verification)) = result, let recorded = await model.record(verification) {
                if recorded.sandboxPurchaseSkipped {
                    dismiss()
                    Toast.show(String(localized: "TestFlight test purchase"),
                               detail: String(localized: "This account isn't on the test purchase allowlist. No benefits were added."))
                } else if product.type == .consumable || model.isPro { onFinish(); dismiss() }
            }
        }
        .presentationDragIndicator(.visible)
        .task(id: account.isSignedIn) {
            model.start()
            if account.isSignedIn { await model.refresh() }
        }
    }

    private var content: some View {
        Group {
            if account.isSignedIn {
                if model.status == nil {
                    ScrollView {
                        introduction
                        ProgressView().padding()
                        Button("Reload") { Task { await model.refresh() } }
                    }
                } else if purchase == .pro {
                    SubscriptionStoreView(productIDs: BillingModel.productIds) {
                        introduction
                    }
                    .subscriptionStoreControlStyle(PlanPickerStyle(crossSell: crossSell))
                    .containerBackground(Color.pageBackground, for: .subscriptionStoreFullHeight)
                    .storeButton(.visible, for: .restorePurchases)
                    .storeButton(.hidden, for: .cancellation)
                } else {
                    pinned {
                        VStack(spacing: Spacing.s) {
                            ProductView(id: purchase == .chat ? BillingModel.chatCreditProductId : BillingModel.creditProductId).productViewStyle(CreditsPurchaseStyle())
                            Button("Restore Purchases") { Task { await model.restore() } }
                                .font(.footnote).foregroundStyle(.secondary).frame(minHeight: 32)
                            crossSell
                        }
                    }
                }
            } else {
                pinned {
                    VStack(spacing: Spacing.m) {
                        Text(signInPrompt)
                            .font(.subheadline).foregroundStyle(.secondary)
                        LoginButtons(fill: .cardBackground, height: 50)
                        Text("Your ledgers and saved records are kept")
                            .font(.footnote).foregroundStyle(.secondary)
                        crossSell
                    }
                }
                .lobeHubVerificationSheet()
            }
        }
        .id(purchase)
    }

    @ViewBuilder
    private func pinned(@ViewBuilder footer: () -> some View) -> some View {
        let footer = footer().multilineTextAlignment(.center).padding(.horizontal, Spacing.l)
        if dynamicTypeSize.isAccessibilitySize {
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    introduction
                    footer
                }
                .padding(.bottom, Spacing.xl)
            }
        } else {
            ScrollView { introduction }
                .safeAreaBar(edge: .bottom) {
                    footer.padding(.top, Spacing.m)
                }
        }
    }

    private var introduction: some View {
        VStack(spacing: Spacing.m) {
            if purchase == .pro {
                ProTicketView(title: String(localized: "Next trip,\nlet's go together"), subtitle: String(localized: "Let Musubi keep you company on every trip"), compact: account.isSignedIn)
            } else if purchase == .chat {
                ProTicketView(title: "½", unit: String(localized: "month of Pro chat AI"), subtitle: String(localized: "Buy once, use as needed"), kind: .chat,
                              balance: account.isSignedIn ? model.status?.chatCredits ?? 0 : nil)
                if let debt = model.status?.chatDebt, debt > 0 {
                    Text("This purchase first covers earlier overage of \(debt.formatted(.percent))").font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                ProTicketView(title: "100", unit: String(localized: "recognitions"), subtitle: String(localized: "Buy once, use as needed"), kind: .images,
                              balance: account.isSignedIn ? model.status?.imageCredits ?? 0 : nil)
            }
            if let message = model.message {
                Text(message).font(.footnote).foregroundStyle(.red)
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.top, Spacing.s)
    }

    private var signInPrompt: LocalizedStringKey {
        switch purchase {
        case .pro: "Sign in, then choose monthly or yearly"
        case .credits: "Sign in so purchased recognitions are saved to your account"
        case .chat: "Sign in so purchased chat AI is saved to your account"
        }
    }

    private var crossSell: some View {
        CrossSellLink(toCredits: purchase == .pro) { purchase = purchase == .pro ? .credits : .pro }
    }
}

struct CrossSellLink: View {
    var toCredits: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.xs) {
                Text(toCredits ? "Just need a few more recognitions?" : "Want more member benefits?").foregroundStyle(Color.secondary)
                Text(toCredits ? "Buy recognitions once" : "See Pro subscription").fontWeight(.semibold)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).accessibilityHidden(true)
            }
            .font(.subheadline)
            .foregroundStyle(Color.accentColor)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(toCredits ? "billing-show-credits" : "billing-show-subscription")
    }
}

private struct PlanPickerStyle<CrossSell: View>: SubscriptionStoreControlStyle {
    var crossSell: CrossSell

    func makeBody(configuration: Configuration) -> some View {
        let options = configuration.options.sorted { isYearly($0.subscription) && !isYearly($1.subscription) }
        SubscriptionPicker {
            HStack(alignment: .top, spacing: Spacing.m) {
                ForEach(options, id: \.subscription.id) { option in
                    SubscriptionPickerOption(option) { PlanStub(product: $0.subscription, isSelected: $0.isSelected) }
                }
            }
            .padding(.top, Spacing.m)
        } confirmation: { option in
            VStack(spacing: Spacing.s) {
                SubscribeButton(option).buttonStyle(.glass(.regular.tint(Color.accentColor))).controlSize(.large).foregroundStyle(.white)
                crossSell
            }
        }
    }
}

private func isYearly(_ product: Product) -> Bool {
    product.subscription?.subscriptionPeriod.unit == .year
}

struct PlanStub: View {
    var yearly: Bool
    var price: String
    var perMonth: String
    var isSelected: Bool

    var body: some View {
        Ticket(stroke: isSelected ? Color.accentColor : Color.kin.opacity(0.2), radius: 18) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(yearly ? "YEARLY" : "MONTHLY").font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(1.5)
                    .foregroundStyle(Color.kin)
                Text(yearly ? "Yearly" : "Monthly").font(.headline)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(price).font(.system(.title3, design: .rounded, weight: .heavy)).monospacedDigit()
                    Text(yearly ? "/year" : "/month").font(.footnote).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.top, Spacing.s)
            }
            .padding(Spacing.m + 2)
        } content: {
            Text(yearly ? "\(perMonth)/month" : "Renews monthly; cancel anytime")
                .font(.caption).foregroundStyle(.secondary)
                .padding(Spacing.m + 2)
        }
        .foregroundStyle(Color.primary)
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Text(verbatim: "选").font(.system(size: 16, weight: .black, design: .serif))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2))
                    .rotationEffect(.degrees(-14))
                    .opacity(0.9)
                    .padding(Spacing.s + 2)
                    .transition(.scale(scale: 1.6).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topLeading) {
            if yearly {
                Text("Best value").font(.system(.caption2, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.cardBackground)
                    .padding(.horizontal, Spacing.s).padding(.vertical, Spacing.xs)
                    .background(Color.kin, in: Capsule())
                    .offset(x: Spacing.m + 2, y: -10)
            }
        }
        .shadow(color: Color.accentColor.opacity(isSelected ? 0.14 : 0), radius: 12, y: 6)
        .animation(.spring(duration: 0.35, bounce: 0.3), value: isSelected)
    }
}

extension PlanStub {
    init(product: Product, isSelected: Bool) {
        self.init(yearly: isYearly(product), price: product.displayPrice,
                  perMonth: (product.price / 12).formatted(product.priceFormatStyle), isSelected: isSelected)
    }
}

private struct CreditsPurchaseStyle: ProductViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        switch configuration.state {
        case .success(let product):
            Button { configuration.purchase() } label: {
                Text("Buy 100 · \(product.displayPrice)").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass(.regular.tint(Color.accentColor))).controlSize(.large).foregroundStyle(.white).fontWeight(.semibold)
            .accessibilityIdentifier("billing-buy-credits")
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 50)
        default:
            Text("Purchases are unavailable right now. Please try again later.").font(.footnote).foregroundStyle(.secondary).frame(minHeight: 50)
        }
    }
}
