import SwiftUI

struct HomeEmptyView: View {
    enum Mode { case start, restoring, restored, offline }

    var mode: Mode = .start
    var hasArchived = false
    var onAsk: (() -> Void)?
    var onManual: () -> Void
    var onDaily: () -> Void = {}
    var onRetry: () -> Void = {}
    var onStartLocally: () -> Void = {}

    var body: some View {
        switch mode {
        case .start:
            VStack(alignment: .leading, spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    Image(.mascot).resizable().scaledToFit().frame(width: 96, height: 96).accessibilityHidden(true)
                    Text(hasArchived || onAsk == nil ? "Where to next?" : "Your first trip starts with a sentence").font(.system(.title2, design: .rounded, weight: .bold))
                        .accessibilityIdentifier("home-empty-title")
                    Text(onAsk == nil ? "Create a trip to record and split spending along the way."
                         : hasArchived ? "Tell me where, how many days, and with whom, and I'll plan each day."
                         : "Tell me where, how many days, and with whom, and I'll plan each day. Snap receipts on the way and the money is recorded and split.")
                        .foregroundStyle(.secondary).lineSpacing(5)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Spacing.m) { startButtons }
                        VStack(alignment: .leading, spacing: Spacing.s) { startButtons }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonBorderShape(.capsule)
                }
                .padding(Spacing.xl).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.xs) { dailyPrompt }
                    VStack(alignment: .leading, spacing: 2) { dailyPrompt }
                }
                .font(.subheadline)
                .padding(.horizontal, Spacing.xs)
            }
        case .restoring, .restored:
            EmptyView()
        case .offline:
            VStack(spacing: 14) {
                status(title: "Can't reach the server", detail: "Your trips and ledgers are still in the cloud.\nThey'll be restored once you're online.") {
                    Image("state-offline").resizable().scaledToFit().frame(width: 120, height: 120).accessibilityHidden(true)
                }
                Button("Retry", action: onRetry)
                    .buttonStyle(.capsule(.primary))
                Button("Start on This iPhone", action: onStartLocally).font(.system(size: 15)).foregroundStyle(.secondary)
            }
            .statusCard()
        }
    }

    @ViewBuilder private var startButtons: some View {
        if let onAsk {
            Button("Tell Me Where", action: onAsk).buttonStyle(.glassProminent).accessibilityIdentifier("home-empty-ask")
            Button("Fill It In Myself", action: onManual).buttonStyle(.glass).accessibilityIdentifier("home-empty-manual")
        } else {
            Button("Fill It In Myself", action: onManual).buttonStyle(.glassProminent).accessibilityIdentifier("home-empty-manual")
        }
    }

    @ViewBuilder private var dailyPrompt: some View {
        Text("Track everyday spending too?").foregroundStyle(.secondary).fixedSize()
        Button("Add an Everyday Ledger", action: onDaily).fixedSize().accessibilityIdentifier("home-empty-daily")
    }

    private func status(title: LocalizedStringKey, detail: LocalizedStringKey, @ViewBuilder icon: () -> some View) -> some View {
        VStack(spacing: 14) {
            icon()
            Text(title).font(.system(size: 20, weight: .bold))
            Text(detail).font(.system(size: 14)).foregroundStyle(.secondary).lineSpacing(4)
        }
        .multilineTextAlignment(.center)
    }
}

private extension View {
    func statusCard() -> some View {
        padding(.vertical, 28).padding(.horizontal, Spacing.xl)
            .frame(maxWidth: .infinity)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }
}
