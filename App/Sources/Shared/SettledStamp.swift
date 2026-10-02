import SwiftUI

struct SettledStamp: View {
    var size: CGFloat = 44

    var body: some View {
        Text(verbatim: "清")
            .font(.custom("Hiragino Mincho ProN", size: size * 0.46).weight(.heavy))
            .foregroundStyle(Color.accentColor)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: max(1.5, size / 18)))
            .rotationEffect(.degrees(-12))
            .opacity(0.9)
            .accessibilityLabel("Settled up")
    }
}
