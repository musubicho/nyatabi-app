import CoreMotion
import SwiftUI

struct LoginScene: View {
    var horizon: CGFloat
    var shown: Set<LoginStage>
    var hop: Int
    var scale: CGFloat = 1
    var backdrop = LoginBackdrop.current

    @State private var tilt = LoginTilt()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .top) {
                Image(backdrop.sky)
                    .resizable().scaledToFill()
                    .frame(width: width + 40, height: horizon + 80)
                    .offset(shift(-0.3))
                    .opacity(shown.contains(.sky) ? 1 : 0)
                    .frame(width: width, height: horizon + 40)
                    .clipped()
                clouds(width: width)
                layer(backdrop.far, width: width * 1.25 * scale, bottom: horizon - 4, depth: 0.35, rise: 50, at: .fuji)
                layer(backdrop.near, width: width * 1.35 * scale, bottom: horizon + 14, depth: 0.7, rise: 70, at: .town)
                cat(width: width)
            }
            .frame(width: width, alignment: .top)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .onAppear { if !reduceMotion { tilt.start() } }
        .onDisappear { tilt.stop() }
    }

    private func layer(_ name: String, width: CGFloat, bottom: CGFloat, depth: Double, rise: CGFloat, at step: LoginStage) -> some View {
        Image(name)
            .resizable().scaledToFit()
            .frame(width: width)
            .alignmentGuide(.top) { $0[.bottom] - bottom }
            .offset(shift(depth))
            .offset(y: shown.contains(step) || reduceMotion ? 0 : rise)
            .opacity(shown.contains(step) ? 1 : 0)
    }

    private func cat(width: CGFloat) -> some View {
        Image("login-cat")
            .resizable().scaledToFit()
            .frame(width: 140 * scale)
            .phaseAnimator([false, true]) { view, up in
                view.offset(y: up && !reduceMotion ? -5 : 0)
            } animation: { _ in .easeInOut(duration: 1.5) }
            .keyframeAnimator(initialValue: CGFloat(0), trigger: hop) { view, lift in
                view.offset(y: -lift).rotationEffect(.degrees(-lift / 6))
            } keyframes: { _ in
                SpringKeyframe(38, duration: 0.25)
                SpringKeyframe(0, duration: 0.25)
                SpringKeyframe(12, duration: 0.15)
                SpringKeyframe(0, duration: 0.2)
            }
            .scaleEffect(shown.contains(.cat) || reduceMotion ? 1 : 0.6, anchor: .bottom)
            .opacity(shown.contains(.cat) ? 1 : 0)
            .alignmentGuide(.top) { $0[.bottom] - (horizon + 6) }
            .offset(x: width / 2 - 70 * scale - Spacing.l)
            .offset(shift(1.1))
    }

    private func clouds(width: CGFloat) -> some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            ZStack(alignment: .topLeading) {
                cloud(width: 110 * scale, top: 70 * scale, speed: 11, phase: 0, span: width, time: time)
                cloud(width: 78 * scale, top: 150 * scale, speed: 7, phase: 260, span: width, time: time).opacity(0.8)
            }
            .frame(width: width, alignment: .topLeading)
        }
        .opacity(shown.contains(.sky) ? 1 : 0)
    }

    private func cloud(width: CGFloat, top: CGFloat, speed: Double, phase: Double, span: CGFloat, time: Double) -> some View {
        let travel = Double(span + width * 2)
        let x = (time * speed + phase).truncatingRemainder(dividingBy: travel) - Double(width)
        return Image("login-cloud").resizable().scaledToFit().frame(width: width).offset(x: x, y: top)
    }

    private func shift(_ depth: Double) -> CGSize {
        CGSize(width: tilt.x * depth * 14, height: tilt.y * depth * 8)
    }
}

enum LoginBackdrop: String, CaseIterable {
    case japan, shanghai, world, newYork = "new-york", paris, london, sydney

    static var current: LoginBackdrop {
        if DeveloperMode.isAvailable,
           let forced = UserDefaults.standard.string(forKey: DeveloperMode.loginBackdropKey).flatMap(LoginBackdrop.init) { return forced }
        return switch Locale.current.region?.identifier {
        case "JP": .japan
        case "CN": .shanghai
        case "US": .newYork
        case "FR": .paris
        case "GB": .london
        case "AU": .sydney
        default: .world
        }
    }

    var sky: String { self == .japan ? "login-sky" : "login-world-sky" }
    var stamp: String { self == .japan ? "cover-fuji" : "cover-suitcase" }

    var far: String {
        switch self {
        case .japan: "login-fuji"
        case .shanghai: "login-shanghai-far"
        case .world: "login-world-far"
        case .newYork: "login-new-york-far"
        case .paris: "login-paris-far"
        case .london: "login-london-far"
        case .sydney: "login-sydney-far"
        }
    }

    var near: String {
        switch self {
        case .japan: "login-town"
        case .shanghai: "login-shanghai-near"
        case .world: "login-world-near"
        case .newYork, .paris, .london, .sydney: "login-promenade-near"
        }
    }
}

@MainActor @Observable
final class LoginTilt {
    private(set) var x = 0.0
    private(set) var y = 0.0
    private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let gravity = motion?.gravity else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                withAnimation(.interpolatingSpring(stiffness: 60, damping: 14)) {
                    self.x = max(-1, min(1, gravity.x * 2))
                    self.y = max(-1, min(1, (gravity.y + 0.7) * 2))
                }
            }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}
