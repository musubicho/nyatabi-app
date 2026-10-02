import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct LedgerLimitView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var ledgers: [Ledger] = []
    @State private var selected: Ledger?
    @State private var showsStore = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xl) {
                ProTicketView(title: "账本数量已达上限", subtitle: "免费版可同时使用 2 本自建账本。\n升级 Pro，给下一趟留个位置。")
                    .padding(.horizontal, Spacing.l).padding(.top, Spacing.xl * 2 + Spacing.l)
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    Button { showsStore = true } label: {
                        HStack {
                            Spacer()
                            Text("升级 Musubicho Pro")
                            Image(systemName: "arrow.right")
                            Spacer()
                        }
                        .frame(minHeight: 38)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .accessibilityIdentifier("billing-upgrade")
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Text("也可以先完成一本账本").font(.subheadline.weight(.semibold))
                        Text("记录会留下，仍可修改和结算。重新打开后再添加新消费。")
                            .font(.footnote).foregroundStyle(.secondary)
                        ForEach(ledgers) { ledger in
                            HStack {
                                Text(ledger.name).font(.subheadline)
                                Spacer()
                                Button("完成") { selected = ledger }.buttonStyle(.bordered).controlSize(.large)
                                    .buttonBorderShape(.capsule).frame(minHeight: 44)
                                    .accessibilityLabel("完成\(ledger.name)")
                            }
                            .padding(.horizontal, Spacing.m).padding(.vertical, Spacing.xs)
                            .background(Color.cardBackground, in: .rect(cornerRadius: Spacing.radius))
                        }
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                .padding(.horizontal, Spacing.xl).padding(.bottom, Spacing.xl)
            }
        }
        .background(Color.pageBackground)
        .overlay(alignment: .topTrailing) {
            Button("关闭", systemImage: "xmark") { dismiss() }
                .font(.system(size: 17, weight: .semibold))
                .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large).buttonBorderShape(.circle)
                .frame(width: 44, height: 44).padding(Spacing.m)
                .accessibilityIdentifier("billing-close")
        }
        .presentationDragIndicator(.visible)
        .task { refresh() }
        .confirmationDialog("完成账本", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }), presenting: selected) { ledger in
            Button("完成「\(ledger.name)」") {
                do { try AppServices.store.archiveLedger(id: ledger.id); refresh() }
                catch { self.error = error.localizedDescription }
            }
        } message: { _ in
            Text("已有记录仍可查看、修改和结算，新增消费和行程需要重新打开。")
        }
        .sheet(isPresented: $showsStore) {
            ProStoreView { showsStore = false; dismiss() }
        }
    }

    private func refresh() {
        do { ledgers = try AppServices.store.ownedActiveLedgers(); error = nil }
        catch { self.error = error.localizedDescription }
    }
}

extension UIViewController {
    func showLedgerLimit(_ error: Error) -> Bool {
        guard error as? BillingAccessError == .ledgerLimit else { return false }
        let controller = UIHostingController(rootView: LedgerLimitView())
        controller.sheetPresentationController?.prefersGrabberVisible = true
        present(controller, animated: true)
        return true
    }
}
