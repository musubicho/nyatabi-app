import LedgerSync
import StoreKit
import SwiftUI

struct BillingSection: View {
    @State private var model = BillingModel.shared
    @State private var showsStore = false
    @State private var managesSubscription = false
    @State private var purchase: ProStoreView.Purchase = .pro
    var showsHeader = true
    var showsCloudUsage = true
    var onShowMemory: () -> Void
    @State private var ledgerCount = 0

    var body: some View {
        Section {
            if let status = model.status {
                Button { if model.isPro { managesSubscription = true } else { purchase = .pro; showsStore = true } } label: {
                    TileRow("Musubicho Pro", subtitle: model.isPro ? nil : "更多账本、图片识别与 Excel 导出", symbol: "sparkles", color: .accentColor, chevron: true) {
                        if model.isPro {
                            Text("PRO").font(.caption2.weight(.bold)).foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.accentColor, in: .rect(cornerRadius: 5))
                        } else {
                            Text("免费版")
                        }
                    }
                }
                LabeledContent("进行中的自建账本", value: model.isPro ? "\(ledgerCount) 本 · 不限数量" : "\(ledgerCount) / 2 本")
                if showsCloudUsage {
                LabeledContent(status.plan == .pro ? "本期图片识别剩余" : "今日图片识别剩余", value: "\(status.images.remaining) / \(status.images.limit) 张")
                Text("\(status.images.resetsAt.formatted(.dateTime.month().day().hour().minute()))重置")
                    .font(.footnote).foregroundStyle(.secondary)
                Button { purchase = .credits; showsStore = true } label: {
                    TileRow("加购识别额度", subtitle: "不自动续费，余额长期有效", symbol: "viewfinder", color: .kin, chevron: true) {
                        Text("\(status.imageCredits) 张").monospacedDigit()
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack {
                        Text(status.plan == .pro ? "本期普通 AI 已用" : "本月普通 AI 已用").font(.subheadline)
                        Spacer()
                        Text("\(status.percentUsed)%").font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                    }
                    ProgressView(value: Double(status.percentUsed), total: 100).tint(.accentColor)
                    Text("\(status.resetsAt.formatted(.dateTime.month().day().locale(Locale(identifier: "zh-Hans"))))重置")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.leading, 32 + Spacing.m)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            if showsCloudUsage { Button(action: onShowMemory) { TileRow("已保存的记忆", symbol: "bookmark", color: .kin, chevron: true) } }
        } header: {
            if showsHeader { Text("Musubicho Pro") }
        } footer: {
            if let message = model.message { Text(message).foregroundStyle(.red) }
            else if showsCloudUsage { Text("图片识别与普通 AI 对话分别计量。对话在云端运行，离开 App 也会继续。") }
            else { Text("LobeHub 图片与对话消耗 LobeHub 额度；账本与导出使用 Musubicho 权益。") }
        }
        .listRowBackground(Color.cardBackground)
        .task {
            model.start()
            await model.refresh()
            ledgerCount = (try? AppServices.store.ownedActiveLedgers().count) ?? 0
        }
        .sheet(isPresented: $showsStore) { ProStoreView(purchase: purchase) }
        .manageSubscriptionsSheet(isPresented: $managesSubscription)
    }
}
