import SwiftUI

struct OnboardingHandoff {
    var choice: WelcomeView.Choice
    var from: CGRect
    var to: CGRect?
    var morphed = false
    var gone = false
}

struct OnboardingHandoffCard: View {
    var handoff: OnboardingHandoff

    var body: some View {
        let frame = handoff.morphed ? handoff.to ?? handoff.from : handoff.from
        ZStack {
            RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous)
                .fill(Color.cardBackground)
                .shadow(color: .black.opacity(handoff.morphed ? 0.04 : 0.12), radius: handoff.morphed ? 4 : 16, y: handoff.morphed ? 1 : 8)
            WelcomeOption(choice: handoff.choice)
                .frame(width: handoff.from.width)
                .opacity(handoff.morphed ? 0 : 1)
                .animation(.easeOut(duration: 0.15), value: handoff.morphed)
        }
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
        .opacity(handoff.gone ? 0 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
