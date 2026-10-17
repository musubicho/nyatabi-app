import SwiftUI

@MainActor @Observable
final class RestoringModel {
    var done = false
}

struct RestoringScreen: View {
    var model: RestoringModel
    var fold: DisplayFold

    var body: some View {
        GeometryReader { geo in
            let spread = StorySpread(size: geo.size, fold: fold.region)
            let single = StoryMetrics(size: geo.size, spread: false)
            ZStack(alignment: .topLeading) {
                RestoringScene(done: model.done, spread: spread != nil)
                    .frame(width: spread?.sceneWidth ?? geo.size.width)
                    .clipped()
                if let spread {
                    caption
                        .padding(.horizontal, Spacing.xl + Spacing.s)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .padding(.leading, spread.pageX)
                        .padding(.trailing, geo.safeAreaInsets.trailing)
                } else {
                    caption
                        .frame(maxWidth: 440, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .top)
                        .padding(.horizontal, Spacing.xl + Spacing.s)
                        .padding(.top, single.horizon + 96 * single.unit)
                }
            }
        }
        .ignoresSafeArea()
        .background(Color.pageBackground)
        .animation(.spring(duration: 0.4, bounce: 0.3), value: model.done)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.s) {
                Text(model.done ? "All back" : "Restoring your trips and ledgers…")
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .contentTransition(.opacity)
                if model.done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.white, Color.matcha)
                        .symbolEffect(.bounce, value: model.done)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            Text(model.done ? "Your trips and ledgers are on this iPhone again." : "You signed in before, so your ledgers are in the cloud.\nThis will only take a moment.")
                .foregroundStyle(.secondary)
                .lineSpacing(4)
                .contentTransition(.opacity)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(model.done ? "home-restored" : "home-restoring")
    }
}

private struct RestoringScene: View {
    var done: Bool
    var spread = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var doneAt: Date?

    private static let stopping = 0.6

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let travel = distance(at: context.date)
            GeometryReader { geo in
                let width = geo.size.width
                let metrics = StoryMetrics(size: geo.size, spread: spread)
                let unit = metrics.unit
                let horizon = metrics.horizon
                let speed = 60 * unit
                ZStack(alignment: .topLeading) {
                    Image("login-sky")
                        .resizable().scaledToFill()
                        .frame(width: width + 60, height: horizon + 120)
                        .offset(x: -30, y: -60 * unit)
                        .frame(width: width, height: horizon + 4, alignment: .topLeading)
                        .clipped()
                    looping(tile: 520 * unit, shift: travel * speed * 0.35, width: width) {
                        standing("login-fuji", width: 330 * unit, x: 30 * unit, base: horizon + 2)
                    }
                    Color.pageBackground
                        .frame(width: width, height: geo.size.height - horizon)
                        .offset(y: horizon)
                    looping(tile: 1211 * unit, shift: travel * speed * 0.7, width: width) {
                        standing("login-town", width: 603 * unit, x: 0, base: horizon + 6)
                        standing("onboarding-home", width: 608 * unit, x: 603 * unit, base: horizon + 6)
                    }
                    looping(tile: width * 2, shift: travel * speed, width: width) {
                        road(width: width * 2).offset(y: horizon + 38 * unit)
                        standing("onboarding-sign", width: 43 * unit, x: width * 0.3, base: horizon + 40 * unit)
                        standing("onboarding-post", width: 37 * unit, x: width * 1.3, base: horizon + 40 * unit)
                    }
                    OnboardingCat(walking: !done, unit: unit)
                        .offset(x: (width - 140 * unit) / 2, y: horizon - 81 * unit)
                    looping(tile: width * 1.2, shift: travel * speed * 1.15, width: width) {
                        standing("onboarding-grass-a", width: 120 * unit, x: width * 0.05, base: horizon + 64 * unit)
                        standing("onboarding-grass-b", width: 120 * unit, x: width * 0.75, base: horizon + 64 * unit)
                    }
                }
                .frame(width: width, height: geo.size.height, alignment: .topLeading)
            }
        }
        .onChange(of: done, initial: true) { _, done in doneAt = done ? .now : nil }
        .accessibilityHidden(true)
    }

    private func distance(at date: Date) -> Double {
        let time = date.timeIntervalSinceReferenceDate
        guard let doneAt else { return time }
        let since = min(date.timeIntervalSince(doneAt), Self.stopping)
        return doneAt.timeIntervalSinceReferenceDate + since - since * since / (2 * Self.stopping)
    }

    private func looping(tile: CGFloat, shift: Double, width: CGFloat, @ViewBuilder content: () -> some View) -> some View {
        let offset = CGFloat(shift.truncatingRemainder(dividingBy: Double(tile)))
        let piece = ZStack(alignment: .topLeading) { content() }
        return ZStack(alignment: .topLeading) {
            ForEach(0..<Int(width / tile) + 2, id: \.self) { index in
                piece.offset(x: CGFloat(index) * tile)
            }
        }
        .offset(x: -offset)
    }

    private func standing(_ name: String, width: CGFloat, x: CGFloat, base: CGFloat) -> some View {
        Image(name)
            .resizable().scaledToFit()
            .frame(width: width)
            .frame(height: base, alignment: .bottom)
            .offset(x: x)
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
