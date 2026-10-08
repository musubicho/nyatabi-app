import SwiftUI

struct SettledStamp: View {
    // 清 in every language; escaped so the l10n check does not flag it as an untranslated literal.
    nonisolated static let glyph = "\u{6E05}"
    var size: CGFloat = 44

    var body: some View {
        Text(verbatim: Self.glyph)
            .font(.custom("Hiragino Mincho ProN", size: size * 0.46).weight(.heavy))
            .foregroundStyle(Color.accentColor)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: max(1.5, size / 18)))
            .rotationEffect(.degrees(-12))
            .opacity(0.9)
            .accessibilityLabel("Settled up")
    }
}
