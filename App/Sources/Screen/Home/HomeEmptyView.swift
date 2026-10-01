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
                    Text(hasArchived ? "下一趟去哪？" : "第一趟旅行，从一句话开始").font(.system(.title2, design: .rounded, weight: .bold))
                        .accessibilityIdentifier("home-empty-title")
                    Text(hasArchived ? "说去哪、几天、和谁，我帮你搭好每天的框架。"
                         : "说去哪、几天、和谁，我帮你搭好每天的框架。路上拍张小票，钱就记好、分好。")
                        .foregroundStyle(.secondary).lineSpacing(5)
                    HStack(spacing: Spacing.m) {
                        Button("说说去哪", action: onAsk).buttonStyle(.borderedProminent).accessibilityIdentifier("home-empty-ask")
                        Button("自己填", action: onManual).buttonStyle(.bordered).accessibilityIdentifier("home-empty-manual")
                    }
                    .controlSize(.large)
                }
                .padding(Spacing.xl).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                HStack(spacing: Spacing.xs) {
                    Text("也记日常开销？").foregroundStyle(.secondary)
                    Button("加一本日常", action: onDaily).accessibilityIdentifier("home-empty-daily")
                }
                .font(.subheadline)
                .padding(.horizontal, Spacing.xs)
            }
        case .restoring:
            status(title: "正在恢复你的旅行和账本…", detail: "你之前登录过，账本都在云端，\n拉回来就好。") {
                RestoringRing()
            }
            .statusCard()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home-restoring")
        case .offline:
            VStack(spacing: 14) {
                status(title: "连不上服务器", detail: "你之前的旅行和账本还在云端，\n连上网就能拉回来。") {
                    Image(systemName: "wifi.slash").font(.system(size: 30, weight: .medium)).foregroundStyle(.secondary)
                        .frame(width: 36, height: 36).accessibilityHidden(true)
                }
                Button(action: onRetry) {
                    Text("重试").font(.body.weight(.semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(.plain)
                Button("先在本机开始", action: onStartLocally).font(.system(size: 15)).foregroundStyle(.secondary)
            }
            .statusCard()
        }
    }

    private func status(title: String, detail: String, @ViewBuilder icon: () -> some View) -> some View {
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
