import SwiftUI

struct HomeEmptyView: View {
    enum Mode { case start, restoring, offline }

    var mode: Mode = .start
    var hasArchived = false
    var onAsk: () -> Void = {}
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
                    Text(hasArchived ? "Where to next?" : "Your first trip starts with a sentence").font(.system(.title2, design: .rounded, weight: .bold))
                        .accessibilityIdentifier("home-empty-title")
                    Text(hasArchived ? "Tell me where, how many days, and with whom, and I'll plan each day."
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
                HStack(spacing: Spacing.xs) {
                    Text("Track everyday spending too?").foregroundStyle(.secondary)
                    Button("Add an Everyday Ledger", action: onDaily).accessibilityIdentifier("home-empty-daily")
                }
                .font(.subheadline)
                .padding(.horizontal, Spacing.xs)
            }
        case .restoring:
            status(title: "Restoring your trips and ledgers…", detail: "You signed in before, so your ledgers are in the cloud.\nThis will only take a moment.") {
                RestoringRing()
            }
            .statusCard()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home-restoring")
        case .offline:
            VStack(spacing: 14) {
                status(title: "Can't reach the server", detail: "Your trips and ledgers are still in the cloud.\nThey'll be restored once you're online.") {
                    Image("state-offline").resizable().scaledToFit().frame(width: 120, height: 120).accessibilityHidden(true)
                }
                Button("Retry", action: onRetry)
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                Button("Start on This iPhone", action: onStartLocally).font(.system(size: 15)).foregroundStyle(.secondary)
            }
            .statusCard()
        }
    }

    @ViewBuilder private var startButtons: some View {
        Button("Tell Me Where", action: onAsk).buttonStyle(.borderedProminent).accessibilityIdentifier("home-empty-ask")
        Button("Fill It In Myself", action: onManual).buttonStyle(.bordered).accessibilityIdentifier("home-empty-manual")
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

private struct RestoringRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.75)
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            .frame(width: 27, height: 27)
            .rotationEffect(.degrees(turning && !reduceMotion ? 360 : 0))
            .animation(reduceMotion ? nil : .linear(duration: 1).repeatForever(autoreverses: false), value: turning)
            .frame(width: 36, height: 36)
            .onAppear { turning = true }
            .accessibilityHidden(true)
    }
}

private extension View {
    func statusCard() -> some View {
        padding(.vertical, 28).padding(.horizontal, Spacing.xl)
            .frame(maxWidth: .infinity)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }
}
