import SwiftUI

struct OnboardingScene: View {
    var progress: CGFloat
    var last: Int
    var walking: Bool
    var facingLeft: Bool
    var entered: Bool
    var beat: Int?
    var animatedBeat: Bool
    var spread = false
    var horizonLimit: CGFloat = .infinity

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let metrics = StoryMetrics(size: geo.size, spread: spread)
            let unit = metrics.unit
            let horizon = min(metrics.horizon, horizonLimit)
            let travel = reduceMotion ? 0 : min(max(progress, 0), CGFloat(last))
            let tilt = min(max(progress - CGFloat(last), 0), 1)
            let dusk = 1 - 0.2 * min(max(travel - 3, 0), 1)
            let shade = Color(red: dusk, green: dusk, blue: 1 - (1 - dusk) * 0.4)
            ZStack(alignment: .topLeading) {
                sky(width: width, horizon: horizon, travel: travel, unit: unit)
                    .opacity(entered ? 1 : 0)
                .animation(.easeOut(duration: 0.9), value: entered)
                wordmark(width: width, horizon: horizon, unit: unit)
                    .opacity(entered ? 1 - min(travel / 0.35, 1) : 0)
                    .animation(.smooth(duration: 0.7).delay(1), value: entered)
                ZStack(alignment: .topLeading) {
                    standing("login-fuji", width: 330 * unit, x: 30 * unit, base: horizon + 2)
                    standing("login-fuji", width: 240 * unit, x: 470 * unit, base: horizon + 2).opacity(0.7)
                    cloud(width: 90 * unit, x: 250 * unit, y: 120 * unit)
                    standing("login-fuji", width: 280 * unit, x: 860 * unit, base: horizon + 2).opacity(0.6)
                    cloud(width: 70 * unit, x: 560 * unit, y: 80 * unit)
                    cloud(width: 80 * unit, x: 830 * unit, y: 110 * unit)
                }
                .colorMultiply(shade)
                .offset(x: -travel * width * 0.35)
                .rise(entered, by: reduceMotion ? 0 : 60, delay: 0.15)
                Color.pageBackground
                    .frame(width: width, height: geo.size.height - horizon + 400)
                    .offset(y: horizon)
                ZStack(alignment: .topLeading) {
                    standing("login-town", width: 603 * unit, x: -40 * unit, base: horizon + 6)
                    standing("onboarding-station", width: 560 * unit, x: 563 * unit, base: horizon + 6)
                    standing("onboarding-home", width: 608 * unit, x: (1123 + 331 * CGFloat(last - 4)) * unit, base: horizon + 6)
                }
                .colorMultiply(shade)
                .offset(x: -travel * width * 0.85)
                .rise(entered, by: reduceMotion ? 0 : 70, delay: 0.3)
                ZStack(alignment: .topLeading) {
                    road(width: width * 7).offset(y: horizon + 38 * unit)
                    standing("onboarding-sign", width: 43 * unit, x: 318 * unit, base: horizon + 40 * unit)
                    standing("onboarding-post", width: 37 * unit, x: 690 * unit, base: horizon + 40 * unit)
                    standing("onboarding-sign", width: 43 * unit, x: 1250 * unit, base: horizon + 40 * unit)
                    standing("onboarding-post", width: 37 * unit, x: 1840 * unit, base: horizon + 40 * unit)
                }
                .offset(x: -travel * width)
                OnboardingCat(walking: walking, pose: Int(progress.rounded()) == 2 ? .snap : .sit, unit: unit, facingLeft: facingLeft)
                    .offset(x: (width - 140 * unit) / 2, y: horizon - 81 * unit)
                    .offset(y: entered || reduceMotion ? 0 : -60)
                    .opacity(entered ? 1 : 0)
                    .animation(.spring(duration: 0.7, bounce: 0.4).delay(0.65), value: entered)
                ZStack(alignment: .topLeading) {
                    standing("onboarding-grass-a", width: 120 * unit, x: 20 * unit, base: horizon + 64 * unit)
                    standing("onboarding-grass-b", width: 120 * unit, x: 290 * unit, base: horizon + 64 * unit)
                    standing("onboarding-grass-a", width: 120 * unit, x: 600 * unit, base: horizon + 64 * unit)
                    standing("onboarding-grass-b", width: 120 * unit, x: 780 * unit, base: horizon + 64 * unit)
                    standing("onboarding-grass-a", width: 120 * unit, x: 930 * unit, base: horizon + 64 * unit)
                    standing("onboarding-grass-b", width: 120 * unit, x: 1170 * unit, base: horizon + 64 * unit)
                    standing("onboarding-grass-a", width: 120 * unit, x: 1420 * unit, base: horizon + 64 * unit)
                    standing("onboarding-grass-b", width: 120 * unit, x: 1650 * unit, base: horizon + 64 * unit)
                    standing("onboarding-grass-a", width: 120 * unit, x: 1880 * unit, base: horizon + 64 * unit)
                    standing("onboarding-grass-b", width: 120 * unit, x: 2060 * unit, base: horizon + 64 * unit)
                    standing("onboarding-grass-a", width: 120 * unit, x: 2290 * unit, base: horizon + 64 * unit)
                    standing("onboarding-grass-b", width: 120 * unit, x: 2480 * unit, base: horizon + 64 * unit)
                }
                .offset(x: -travel * width * 1.15)
                .rise(entered, by: reduceMotion ? 0 : 30, delay: 0.45)
                ZStack {
                    if let beat {
                        OnboardingBeat(page: beat, animated: animatedBeat && !reduceMotion, size: geo.size, unit: unit, horizon: horizon)
                            .id(beat)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: beat)
            }
            .frame(width: width, height: geo.size.height, alignment: .topLeading)
            .offset(y: spread ? 0 : -200 * unit * tilt)
        }
        .accessibilityHidden(true)
    }

    private func wordmark(width: CGFloat, horizon: CGFloat, unit: CGFloat) -> some View {
        let frameHeight = horizon + 120
        let fillWidth = max(width + 60, frameHeight * 2 / 3)
        let fillHeight = fillWidth * 3 / 2
        let sunY = fillHeight * 0.29 - (fillHeight - frameHeight) / 2 - 60 * unit
        return BrandWordmark(height: 20 * unit, accentDot: false)
            .foregroundStyle(.white)
            .position(x: width / 2, y: sunY)
    }

    private func sky(width: CGFloat, horizon: CGFloat, travel: CGFloat, unit: CGFloat) -> some View {
        let frameHeight = horizon + 120
        let fillWidth = max(width + 60, frameHeight * 2 / 3)
        let fillHeight = fillWidth * 3 / 2
        let top = (frameHeight - fillHeight) / 2 - 60 * unit
        let sun = fillWidth * 0.34
        let noon = top + fillHeight * 0.293
        let dusk = horizon - 70 * unit
        let sunY = travel <= 3
            ? noon + (dusk - noon) * travel / 3
            : dusk + (horizon + sun * 0.55 - dusk) * min((travel - 3) / 0.5, 1)
        let moon = fillWidth * 0.2
        let moonrise = 1 - pow(1 - min(max(travel - 3, 0), 1), 2)
        let moonY = horizon + moon * 0.6 + (100 * unit - horizon - moon * 0.6) * moonrise
        return ZStack(alignment: .topLeading) {
            backdrop("onboarding-sky-day", width: width, horizon: horizon, unit: unit, drift: travel * width * 0.02)
            Image("onboarding-sun").resizable()
                .frame(width: sun, height: sun)
                .position(x: width / 2 - travel * width * 0.05, y: sunY)
            LinearGradient(colors: [Color(red: 0.78, green: 0.68, blue: 0.88), Color(red: 1, green: 0.74, blue: 0.58)],
                           startPoint: .top, endPoint: .bottom)
                .blendMode(.multiply)
                .opacity(min(max(travel - 2, 0), 1))
            backdrop("onboarding-sky-night", width: width, horizon: horizon, unit: unit, drift: 0)
                .opacity(min(max((travel - 3.2) / 0.8, 0), 1))
            Image("onboarding-moon").resizable()
                .frame(width: moon, height: moon)
                .position(x: width / 2 + width * 0.3 * (1 - moonrise), y: moonY)
        }
        .frame(width: width, height: horizon + 4, alignment: .topLeading)
        .clipped()
    }

    private func backdrop(_ name: String, width: CGFloat, horizon: CGFloat, unit: CGFloat, drift: CGFloat) -> some View {
        Image(name)
            .resizable().scaledToFill()
            .frame(width: width + 60, height: horizon + 120)
            .offset(x: -30 - drift, y: -60 * unit)
            .frame(width: width, height: horizon + 4, alignment: .topLeading)
            .clipped()
    }

    private func standing(_ name: String, width: CGFloat, x: CGFloat, base: CGFloat) -> some View {
        Image(name)
            .resizable().scaledToFit()
            .frame(width: width)
            .frame(height: base, alignment: .bottom)
            .offset(x: x)
    }

    private func cloud(width: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let drift = sin(context.date.timeIntervalSinceReferenceDate * .pi / 9) * 14
            Image("login-cloud").resizable().scaledToFit()
                .frame(width: width)
                .offset(x: x + drift, y: y)
        }
    }

    private func road(width: CGFloat) -> some View {
        Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: width, y: 0))
        }
        .stroke(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 4, dash: [28, 24]))
        .frame(width: width, height: 4)
    }
}

private extension View {
    func rise(_ entered: Bool, by distance: CGFloat, delay: Double) -> some View {
        offset(y: entered ? 0 : distance)
            .opacity(entered ? 1 : 0)
            .animation(.smooth(duration: 1).delay(delay), value: entered)
    }
}
