import SwiftUI

struct OnboardingScene: View {
    var progress: CGFloat
    var walking: Bool
    var facingLeft: Bool
    var entered: Bool
    var beat: Int?
    var animatedBeat: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let unit = width / 390
            let horizon = geo.size.height * 0.56
            let travel = reduceMotion ? 0 : min(max(progress, 0), 2)
            let tilt = min(max(progress - 2, 0), 1)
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
                    cloud(width: 70 * unit, x: 560 * unit, y: 80 * unit)
                }
                .offset(x: -travel * width * 0.35)
                .rise(entered, by: reduceMotion ? 0 : 60, delay: 0.15)
                Color.pageBackground
                    .frame(width: width, height: geo.size.height - horizon + 400)
                    .offset(y: horizon)
                ZStack(alignment: .topLeading) {
                    standing("login-town", width: 603 * unit, x: -40 * unit, base: horizon + 6)
                    standing("onboarding-home", width: 608 * unit, x: 563 * unit, base: horizon + 6)
                }
                .offset(x: -travel * width * 0.7)
                .rise(entered, by: reduceMotion ? 0 : 70, delay: 0.3)
                ZStack(alignment: .topLeading) {
                    road(width: width * 4).offset(y: horizon + 38 * unit)
                    standing("onboarding-sign", width: 43 * unit, x: 318 * unit, base: horizon + 40 * unit)
                    standing("onboarding-post", width: 37 * unit, x: 690 * unit, base: horizon + 40 * unit)
                }
                .offset(x: -travel * width)
                OnboardingCat(walking: walking, rest: beat == 1 ? "onboarding-cat-snap" : "login-cat", unit: unit, facingLeft: facingLeft)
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
                }
                .offset(x: -travel * width * 1.15)
                .rise(entered, by: reduceMotion ? 0 : 30, delay: 0.45)
                ZStack {
                    if let beat {
                        OnboardingBeat(page: beat, animated: animatedBeat && !reduceMotion, size: geo.size, horizon: horizon)
                            .id(beat)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: beat)
            }
            .frame(width: width, height: geo.size.height, alignment: .topLeading)
            .offset(y: -160 * unit * tilt)
        }
        .accessibilityHidden(true)
    }

    private func wordmark(width: CGFloat, horizon: CGFloat, unit: CGFloat) -> some View {
        let frameHeight = horizon + 120
        let fillWidth = max(width + 60, frameHeight * 2 / 3)
        let fillHeight = fillWidth * 3 / 2
        let sunY = fillHeight * 0.29 - (fillHeight - frameHeight) / 2 - 60 * unit
        return Text(verbatim: "Musubicho")
            .font(.custom("HiraMinProN-W6", size: 22 * unit))
            .foregroundStyle(.white)
            .fixedSize()
            .position(x: width / 2, y: sunY)
    }

    private func sky(width: CGFloat, horizon: CGFloat, travel: CGFloat, unit: CGFloat) -> some View {
        Image("login-sky")
            .resizable().scaledToFill()
            .frame(width: width + 60, height: horizon + 120)
            .offset(x: -30 - travel * width * 0.02, y: (travel * 28 - 60) * unit)
            .frame(width: width, height: horizon + 4, alignment: .topLeading)
            .overlay {
                LinearGradient(colors: [Color(red: 0.78, green: 0.68, blue: 0.88), Color(red: 1, green: 0.74, blue: 0.58)],
                               startPoint: .top, endPoint: .bottom)
                    .blendMode(.multiply)
                    .opacity(min(max(travel - 1, 0), 1))
            }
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
