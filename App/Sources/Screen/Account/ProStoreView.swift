import StoreKit
import SwiftUI

struct ProStoreView: View {
    enum Purchase: Hashable { case pro, credits }
    @Environment(\.dismiss) private var dismiss
    @State private var account = AccountModel.shared
    @State private var model = BillingModel.shared
    @State var purchase: Purchase = .pro
    var onFinish: () -> Void = {}

    var body: some View {
        NavigationStack {
            content
                .background(Color.pageBackground)
                .navigationTitle(purchase == .pro ? "Musubicho Pro" : "加购识别额度")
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
                    .subscriptionStoreControlStyle(.prominentPicker)
                    .subscriptionStoreButtonLabel(.multiline)
                    .containerBackground(Color.pageBackground, for: .subscriptionStoreFullHeight)
                    .storeButton(.visible, for: .restorePurchases)
                    .storeButton(.hidden, for: .cancellation)
                } else {
                    ScrollView {
                        VStack(spacing: Spacing.xl) {
                            introduction
                            ProductView(id: BillingModel.creditProductId) {
                                Image(systemName: "viewfinder").foregroundStyle(Color.kin)
                            }
                            .productViewStyle(.compact)
                            .padding(.horizontal, Spacing.xl)
                            Button("恢复购买") { Task { await model.restore() } }
                                .font(.footnote)
                        }
                        .padding(.bottom, Spacing.xl)
                    }
                }
            } else {
                ScrollView {
                    VStack(spacing: Spacing.xl) {
                        introduction
                        VStack(spacing: Spacing.l) {
                            Text(purchase == .pro ? "登录后，选择适合你的月付或年付" : "登录后，加购额度会保存在你的账号中")
                                .font(.subheadline).foregroundStyle(.secondary)
                            LoginButtons(height: 50)
                            Text("账本和已保存的记录都会保留")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, Spacing.xl)
                    }
                    .padding(.bottom, Spacing.xl)
                }
                .lobeHubVerificationSheet()
            }
        }
        .id(purchase)
    }

    private var introduction: some View {
        VStack(spacing: Spacing.m) {
            ProTicketView(title: purchase == .pro ? "下一趟，也一起出发" : "100 张识别额度",
                          subtitle: purchase == .pro ? "让饭团陪你记好每一趟旅行" : "一次购买，按需使用", credits: purchase == .credits, showsBrand: false)
            if purchase == .credits, account.isSignedIn {
                Text("加购剩余 \(model.status?.imageCredits ?? 0) 张").font(.subheadline.weight(.semibold)).monospacedDigit()
            }
            if let message = model.message {
                Text(message).font(.footnote).foregroundStyle(.red).padding(.horizontal, Spacing.xl)
            }
            Button { purchase = purchase == .pro ? .credits : .pro } label: {
                HStack(spacing: Spacing.m) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(purchase == .pro ? "只想多识别几张？" : "想要更多会员权益？").font(.subheadline.weight(.semibold))
                        Text(purchase == .pro ? "无需订阅，单次加购识别额度" : "了解 Pro 订阅，按月补充额度")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(Spacing.m)
                .background(Color.cardBackground, in: .rect(cornerRadius: Spacing.radius))
            }
            .buttonStyle(.plain).padding(.horizontal, Spacing.xl)
            .accessibilityIdentifier(purchase == .pro ? "billing-show-credits" : "billing-show-subscription")
        }
    }
}

struct ProTicketView: View {
    var title: String
    var subtitle: String
    var credits = false
    var showsBrand = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Spacing.l) {
                if showsBrand {
                    HStack(spacing: Spacing.s) {
                        Text("MUSUBICHO").font(.system(size: 12, weight: .semibold, design: .monospaced)).tracking(2)
                        Text(credits ? "CREDIT" : "PRO").font(.system(size: 11, weight: .heavy, design: .rounded))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Color.kin.opacity(0.14), in: Capsule())
                    }
                    .foregroundStyle(Color.kin)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(credits ? "Musubicho 识别额度" : "Musubicho Pro")
                }
                if dynamicTypeSize.isAccessibilitySize {
                    illustration.frame(maxWidth: .infinity)
                    heading
                } else {
                    HStack(alignment: .center, spacing: Spacing.s) {
                        heading
                        illustration
                    }
                }
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.top, showsBrand ? 36 : Spacing.m)
            .padding(.bottom, Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.kin.opacity(0.07))
            VStack(alignment: .leading, spacing: Spacing.l) {
                if credits {
                    benefit("viewfinder", "100 张图片识别", detail: "小票、支付与预订截图")
                    benefit("clock", "单次购买，不自动续费", detail: "加购余额长期有效")
                    benefit("gift", "先用免费或订阅额度", detail: "用完再扣加购余额")
                    Text("无需订阅 Pro；加购只增加图片识别额度，不包含会员权益。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    benefit("book.closed", "不限自建账本", detail: "日常、旅行，都有位置")
                    benefit("viewfinder", "每月 300 张云端识别", detail: "小票、支付与预订截图")
                    benefit("sparkles", "50 倍云端 AI 额度", detail: "让饭团多帮你一点")
                    benefit("tablecells", "Excel 账本导出", detail: "旅途结束，好好收好")
                }
            }
            .padding(Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { PerforatedEdge().fill(Color.cardBackground) }
        }
        .background(Color.pageBackground)
        .accessibilityIdentifier("pro-ticket")
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(title).font(.system(.title2, design: .rounded, weight: .heavy)).fixedSize(horizontal: false, vertical: true)
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var illustration: some View {
        Image("pro-cat").resizable().scaledToFit().frame(width: 136, height: 126).rotationEffect(.degrees(-3))
            .accessibilityHidden(true)
    }

    private func benefit(_ symbol: String, _ title: String, detail: String) -> some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium)).foregroundStyle(Color.kin)
                .frame(width: 36, height: 36).background(Color.kin.opacity(0.08), in: .rect(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
