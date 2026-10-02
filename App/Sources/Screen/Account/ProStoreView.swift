import StoreKit
import SwiftUI

struct ProStoreView: View {
    enum Purchase: Hashable { case pro, credits }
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
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.system(size: 17, weight: .semibold))
                                .frame(width: 44, height: 44).contentShape(Circle())
                        }
                            .buttonStyle(.plain).accessibilityLabel("关闭")
                            .accessibilityIdentifier("pro-close")
                    }
                }
        }
        .inAppPurchaseOptions { _ in
            guard let token = model.status?.appAccountToken else { return [] }
            return [.appAccountToken(token)]
        }
        .onInAppPurchaseCompletion { product, result in
            if case .success(.success(let verification)) = result, await model.record(verification) {
                if product.type == .consumable || model.isPro { onFinish(); dismiss() }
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
                        Button("重新加载") { Task { await model.refresh() } }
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
                            ProductView(id: BillingModel.creditProductId).productViewStyle(CreditsPurchaseStyle())
                            Button("恢复购买") { Task { await model.restore() } }
                                .font(.footnote).foregroundStyle(.secondary).frame(minHeight: 32)
                            crossSell
                        }
                    }
                }
            } else {
                pinned {
                    VStack(spacing: Spacing.m) {
                        Text(purchase == .pro ? "登录后，选择月付或年付" : "登录后，加购额度会保存在你的账号中")
                            .font(.subheadline).foregroundStyle(.secondary)
                        LoginButtons(fill: .cardBackground, height: 50)
                        Text("账本和已保存的记录都会保留")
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
                .safeAreaInset(edge: .bottom) {
                    footer.padding(.top, Spacing.m).background(Color.pageBackground)
                }
        }
    }

    private var introduction: some View {
        VStack(spacing: Spacing.m) {
            if purchase == .pro {
                ProTicketView(title: "下一趟，\n也一起出发", subtitle: "让饭团陪你记好每一趟旅行", compact: account.isSignedIn)
            } else {
                ProTicketView(title: "100", unit: "张识别", subtitle: "一次购买，按需使用", credits: true,
                              balance: account.isSignedIn ? model.status?.imageCredits ?? 0 : nil)
            }
            if let message = model.message {
                Text(message).font(.footnote).foregroundStyle(.red)
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.top, Spacing.s)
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
                Text(toCredits ? "只想多识别几张？" : "想要更多会员权益？").foregroundStyle(Color.secondary)
                Text(toCredits ? "单次加购识别额度" : "了解 Pro 订阅").fontWeight(.semibold)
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
                Text(yearly ? "年付" : "月付").font(.headline)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(price).font(.system(.title3, design: .rounded, weight: .heavy)).monospacedDigit()
                    Text(yearly ? "/年" : "/月").font(.footnote).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.top, Spacing.s)
            }
            .padding(Spacing.m + 2)
        } content: {
            Text(yearly ? "折合 \(perMonth)/月" : "按月续费，随时可取消")
                .font(.caption).foregroundStyle(.secondary)
                .padding(Spacing.m + 2)
        }
        .foregroundStyle(Color.primary)
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Text("选").font(.system(size: 16, weight: .black, design: .serif))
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
                Text("更划算").font(.system(.caption2, design: .rounded, weight: .bold))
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
                Text("购买 100 张 · \(product.displayPrice)").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass(.regular.tint(Color.accentColor))).controlSize(.large).foregroundStyle(.white).fontWeight(.semibold)
            .accessibilityIdentifier("billing-buy-credits")
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 50)
        default:
            Text("暂时无法购买，请稍后再试").font(.footnote).foregroundStyle(.secondary).frame(minHeight: 50)
        }
    }
}
