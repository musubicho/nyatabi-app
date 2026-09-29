import LedgerSync
import StoreKit
import SwiftUI

struct BillingSection: View {
    @State private var model = BillingModel.shared
    @State private var showsStore = false
    @State private var managesSubscription = false
    var showsHeader = true
    var onShowMemory: () -> Void

    var body: some View {
        Section {
            if let status = model.status {
                Button { if status.plan == .pro { managesSubscription = true } else { showsStore = true } } label: {
                    TileRow("Musubicho Cloud", subtitle: status.plan == .pro ? nil : "升级 Pro，额度更高", symbol: "sparkles", color: .accentColor, chevron: true) {
                        if status.plan == .pro {
                            Text("PRO").font(.caption2.weight(.bold)).foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.accentColor, in: .rect(cornerRadius: 5))
                        } else {
                            Text("免费版")
                        }
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack {
                        Text(status.plan == .pro ? "本期已用" : "本月已用").font(.subheadline)
                        Spacer()
                        Text("\(status.percentUsed)%").font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                    }
                    ProgressView(value: Double(status.percentUsed), total: 100).tint(.accentColor)
                    Text("\(status.resetsAt.formatted(.dateTime.month().day().locale(Locale(identifier: "zh-Hans"))))\(status.plan == .pro ? "续订后重置" : "重置")")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.leading, 32 + Spacing.m)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            Button(action: onShowMemory) { TileRow("已保存的记忆", symbol: "bookmark", color: .kin, chevron: true) }
        } header: {
            if showsHeader { Text("AI 助手") }
        } footer: {
            if let message = model.message { Text(message).foregroundStyle(.red) } else { Text("对话在云端运行，离开 App 也会继续。") }
        }
        .listRowBackground(Color.cardBackground)
        .task {
            model.start()
            await model.refresh()
        }
        .sheet(isPresented: $showsStore) { ProStoreView() }
        .manageSubscriptionsSheet(isPresented: $managesSubscription)
    }
}

struct ProStoreView: View {
    @Environment(\.dismiss) private var dismiss
    private let model = BillingModel.shared
    var onFinish: () -> Void = {}

    var body: some View {
        SubscriptionStoreView(productIDs: BillingModel.productIds) {
            VStack(spacing: Spacing.m) {
                Image(systemName: "sparkles")
                    .font(.largeTitle)
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .background(Color.accentColor, in: .rect(cornerRadius: 18))
                Text("Musubicho Pro").font(.largeTitle.bold())
                Text("让 AI 助手陪你记完每一趟旅行").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Label("AI 记账额度大幅提高，日常和旅行都够用", systemImage: "checkmark")
                    Label("导出 Excel 账单", systemImage: "checkmark")
                }
                .padding(.top, Spacing.s)
            }
            .padding()
        }
        .storeButton(.visible, for: .restorePurchases)
        .inAppPurchaseOptions { _ in
            guard let token = model.status?.appAccountToken else { return [] }
            return [.appAccountToken(token)]
        }
        .onInAppPurchaseCompletion { _, result in
            if case .success(.success(let verification)) = result {
                await model.record(verification)
                onFinish()
                dismiss()
            }
        }
    }
}
