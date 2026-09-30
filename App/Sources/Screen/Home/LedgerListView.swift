import SwiftUI

struct LedgerHomeEmptyView: View {
    var onCreate: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Image(.mascot).resizable().scaledToFit().frame(width: 96, height: 96).accessibilityHidden(true)
            Text("从第一笔开始").font(.system(.title2, design: .rounded, weight: .bold))
            Text("旅行、聚餐，或是日常开销。\n建好账本，说一句话或拍张小票，就能交给 AI 整理。")
                .foregroundStyle(.secondary).lineSpacing(5)
            Button("创建第一个账本", action: onCreate).buttonStyle(.borderedProminent).controlSize(.large)
        }
        .padding(Spacing.xl).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }
}
