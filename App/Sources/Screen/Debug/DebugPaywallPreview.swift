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
                        ProTicketView(title: "100", unit: "张识别", subtitle: "一次购买，按需使用", kind: .images, balance: 12)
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
            .safeAreaBar(edge: .bottom) {
                VStack(spacing: Spacing.s) {
                    Button {} label: {
                        Text(credits ? "Buy 100 · \("¥6.00")" : yearly ? "Yearly" : "Monthly").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass(.regular.tint(Color.accentColor))).controlSize(.large).foregroundStyle(.white).fontWeight(.semibold)
                    Text(credits ? "Restore Purchases" : "Renews monthly; cancel anytime").font(.footnote).foregroundStyle(.secondary)
                    CrossSellLink(target: credits ? .pro : .images) { credits.toggle() }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.top, Spacing.m)
            }
            .background(Color.pageBackground)
            .navigationTitle("Preview · Signed In")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                        .buttonBorderShape(.circle)
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}
