#if DEBUG
import SwiftUI

struct DebugPaywallPreview: View {
    @Environment(\.dismiss) private var dismiss
    @State private var credits = false
    @State private var yearly = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.m) {
                    if credits {
                        ProTicketView(title: "100", unit: "张识别", subtitle: "一次购买，按需使用", credits: true, balance: 12)
                    } else {
                        ProTicketView(title: "下一趟，\n也一起出发", compact: true)
                        HStack(alignment: .top, spacing: Spacing.m) {
                            Button { yearly = true } label: { PlanStub(yearly: true, price: "¥98.00", perMonth: "¥8.17", isSelected: yearly) }
                            Button { yearly = false } label: { PlanStub(yearly: false, price: "¥12.00", perMonth: "", isSelected: !yearly) }
                        }
                        .buttonStyle(.plain)
                        .padding(.top, Spacing.m)
                    }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.top, Spacing.s)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: Spacing.s) {
                    Button {} label: {
                        Text(credits ? "购买 100 张 · ¥6.00" : yearly ? "订阅年付" : "订阅月付").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass(.regular.tint(Color.accentColor))).controlSize(.large).foregroundStyle(.white).fontWeight(.semibold)
                    Text(credits ? "恢复购买" : "到期自动续费，可随时在系统设置中取消").font(.footnote).foregroundStyle(.secondary)
                    CrossSellLink(toCredits: !credits) { credits.toggle() }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.top, Spacing.m)
                .background(Color.pageBackground)
            }
            .background(Color.pageBackground)
            .navigationTitle("预览 · 已登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}
#endif
