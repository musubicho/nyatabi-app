import SwiftUI

struct OnboardingSplash: View {
    var name: String

    var body: some View {
        VStack(spacing: Spacing.l) {
            Image(.mascot)
                .resizable().scaledToFit()
                .frame(width: 120, height: 120)
                .accessibilityHidden(true)
            Image("Wordmark", label: Text(verbatim: "Nyatabi"))
                .resizable().scaledToFit()
                .frame(height: 40)
            Text("Welcome, \(name)")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.pageBackground)
        .ignoresSafeArea()
        .accessibilityElement(children: .combine)
    }
}
