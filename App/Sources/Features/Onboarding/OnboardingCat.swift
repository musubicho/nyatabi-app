import SwiftUI

struct OnboardingCat: View {
    var walking: Bool
    var rest = "login-cat"
    var unit: CGFloat
    var facingLeft = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var changedAt = Date.distantPast

    private static let bridge = 4
    private static let bridgeStep = 0.08

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let bridged = Int(context.date.timeIntervalSince(changedAt) / Self.bridgeStep)
            Group {
                if !reduceMotion, bridged < Self.bridge {
                    sprite("onboarding-cat-settle-\(walking ? Self.bridge - bridged : bridged + 1)")
                } else if walking {
                    sprite("onboarding-cat-walk-\(Int(time / 0.15) % 4 + 1)")
                } else {
                    sprite(rest).offset(y: -(sin(time * 2 * .pi / 5.6) + 1) * 1.5)
                }
            }
            .scaleEffect(x: facingLeft ? -1 : 1)
            .frame(width: 140 * unit, height: 140 * unit, alignment: .bottom)
            .transaction { $0.animation = nil }
        }
        .keyframeAnimator(initialValue: 0.0, trigger: rest) { content, lift in
            content.offset(y: -lift)
        } keyframes: { _ in
            SpringKeyframe(reduceMotion ? 0 : 10, duration: 0.12)
            SpringKeyframe(0, duration: 0.24)
        }
        .onChange(of: walking) { changedAt = .now }
    }

    private func sprite(_ name: String) -> some View {
        Image(name).resizable().scaledToFit().frame(width: 130 * unit)
    }
}
