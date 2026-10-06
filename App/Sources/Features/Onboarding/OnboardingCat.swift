import SwiftUI

struct OnboardingCat: View {
    enum Pose { case sit, snap }

    var walking: Bool
    var pose: Pose = .sit
    var unit: CGFloat
    var facingLeft = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var change: Change

    init(walking: Bool, pose: Pose = .sit, unit: CGFloat, facingLeft: Bool = false) {
        self.walking = walking
        self.pose = pose
        self.unit = unit
        self.facingLeft = facingLeft
        _change = State(initialValue: Change(walking: walking, pose: pose, at: .distantPast))
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            // onChange lands one render late; treat a value it hasn't recorded yet as changing right now so the first frame of the transition shows instead of its end state.
            let current = change.walking == walking ? change : Change(walking: walking, pose: pose, at: context.date)
            let frame = Self.frame(walking: walking, pose: pose, from: current.pose,
                                   elapsed: reduceMotion ? .infinity : max(context.date.timeIntervalSince(current.at), 0),
                                   time: reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate)
            Image(frame).resizable().scaledToFit()
                .frame(width: (frame.hasPrefix("onboarding-cat-snap") ? 210 : 130) * unit)
                .scaleEffect(x: facingLeft ? -1 : 1)
                .frame(width: 140 * unit, height: 140 * unit, alignment: .bottom)
                .transaction { $0.animation = nil }
        }
        .onChange(of: walking) { change = Change(walking: walking, pose: pose, at: .now) }
    }

    static func frame(walking: Bool, pose: Pose, from: Pose, elapsed: TimeInterval, time: TimeInterval) -> String {
        if walking {
            let bridge = from == .snap ? snapToWalk : sitToWalk
            if let step = step(in: bridge, at: elapsed) { return step }
            return "onboarding-cat-walk-\(Int(time / 0.1) % 8 + 1)"
        }
        if let step = step(in: settle, at: elapsed) { return step }
        let rested = elapsed - total(settle)
        if pose == .snap {
            return step(in: snap, at: rested) ?? "onboarding-cat-snap-8"
        }
        return step(in: idle, at: (rested.isFinite ? rested : 0).truncatingRemainder(dividingBy: total(idle))) ?? "onboarding-cat-idle-1"
    }

    private struct Change {
        var walking: Bool
        var pose: Pose
        var at: Date
    }

    private typealias Step = (name: String, duration: TimeInterval)

    private static func steps(_ set: String, _ frames: [Int], _ duration: TimeInterval) -> [Step] {
        frames.map { ("onboarding-cat-\(set)-\($0)", duration) }
    }

    private static let settle = steps("settle", Array(1...8), 0.07)
    private static let snap = steps("snap", Array(1...8), 0.09)
    private static let sitToWalk = steps("settle", Array((1...8).reversed()), 0.045)
    private static let snapToWalk = steps("snap", [8, 7, 6, 5], 0.05) + steps("settle", [3, 2, 1], 0.05)
    private static let idle: [Step] = [
        ("onboarding-cat-idle-1", 1.4), ("onboarding-cat-idle-2", 0.14), ("onboarding-cat-idle-1", 1.0),
        ("onboarding-cat-idle-3", 0.16), ("onboarding-cat-idle-4", 0.16), ("onboarding-cat-idle-5", 0.22), ("onboarding-cat-idle-4", 0.16),
        ("onboarding-cat-idle-1", 1.2), ("onboarding-cat-idle-6", 0.16), ("onboarding-cat-idle-7", 0.5), ("onboarding-cat-idle-8", 0.16),
    ]

    private static func total(_ steps: [Step]) -> TimeInterval {
        steps.reduce(0) { $0 + $1.duration }
    }

    private static func step(in steps: [Step], at elapsed: TimeInterval) -> String? {
        var end: TimeInterval = 0
        for step in steps {
            end += step.duration
            if elapsed < end { return step.name }
        }
        return nil
    }
}
