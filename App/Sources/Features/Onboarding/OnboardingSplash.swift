import SwiftUI

struct OnboardingSplash: View {
    var name: String
    var leading: CGFloat = 0
    var trailing: CGFloat = 0

    var body: some View {
        VStack(spacing: Spacing.l) {
            Image(.mascot)
                .resizable().scaledToFit()
                .frame(width: 120, height: 120)
                .accessibilityHidden(true)
            BrandWordmark(height: 40)
            Text("Welcome, \(name)")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.leading, leading)
        .padding(.trailing, trailing)
        .background(Color.pageBackground)
        .ignoresSafeArea()
        .accessibilityElement(children: .combine)
    }
}
