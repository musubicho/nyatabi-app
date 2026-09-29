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
                HStack {
                    Text("Musubicho Cloud")
                    Spacer()
                    Text(status.plan == .pro ? "PRO" : "免费版")
                        .font(status.plan == .pro ? .caption.weight(.semibold) : .body)
                        .foregroundStyle(status.plan == .pro ? Color.white : Color.secondary)
                        .padding(.horizontal, status.plan == .pro ? 8 : 0)
                        .background(status.plan == .pro ? Color.accentColor : Color.clear, in: .rect(cornerRadius: 6))
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack {
                        Text(status.plan == .pro ? "本期已用" : "本月已用")
                        Spacer()
                        Text("\(status.percentUsed)%").fontWeight(.semibold)
                    }
                    ProgressView(value: Double(status.percentUsed), total: 100)
                        .tint(status.percentUsed >= 90 ? Color.accentColor : Color.blue)
                    Text(status.plan == .pro ? "\(status.resetsAt.formatted(.dateTime.month().day()))续订后重置" : "\(status.resetsAt.formatted(.dateTime.month().day()))重置")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if status.plan == .pro {
                    Button("管理订阅") { managesSubscription = true }
                } else {
                    Button("升级到 Musubicho Pro") { showsStore = true }.fontWeight(.semibold)
                    Button("恢复购买") { Task { await model.restore() } }
                }
            } else {
                ProgressView()
            }
            Button("已保存的记忆", action: onShowMemory)
        } header: {
            if showsHeader { Text("AI 助手") }
        } footer: {
            if let message = model.message { Text(message).foregroundStyle(.red) }
        }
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
