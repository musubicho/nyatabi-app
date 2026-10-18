import SwiftUI

struct OnboardingView: View {
    private enum Exit {
        case none, covering, covered, revealing
        var showsOnboarding: Bool { self == .none || self == .covering }
    }

    var name: String
    var avatar: String?
    var fold: DisplayFold
    var startPage = 0
    var focusesName = false
    var onChoose: (WelcomeView.Choice, String, String?) throws -> Void
    var onFinished: () -> Void = {}
    var onPickAvatar: (String, String?, @escaping (String?) -> Void) -> Void = { _, _, _ in }

    @State private var page: Int? = 0
    @State private var offset: CGFloat = 0
    @State private var walking = false
    @State private var facingLeft = false
    @State private var entered = false
    @State private var beat: Int?
    @State private var animatedBeat = false
    @State private var played: Set<Int> = [0]
    @State private var exit = Exit.none
    @State private var welcomedName = ""
    @State private var captionHeights: [Int: CGFloat] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Page dots, the gap under them, the large Next button and its bottom padding.
    private static let controlsHeight: CGFloat = 7 + Spacing.xl + 50 + Spacing.l

    private let story: [(title: LocalizedStringKey, detail: LocalizedStringKey)] = [
        ("Travel, and leave the money to me", "Bring Musubi along. Plan, record and split — just say it."),
        ("Say it, and the plan's ready", "Tell Musubi where and for how long. Drop in a booking screenshot and the hotel slots in too."),
        ("Snap it, and it's recorded", "Amount, merchant, who paid and how to split — Musubi reads it all. Got it wrong? Undo."),
        ("Say it, and it's fixed", "No forms. Who's treating, who had the drinks — just tell Musubi."),
        ("Where you went, what you spent", "Musubi traces your route as you travel and pins each expense where it happened. Replay the whole trip when you're home."),
        ("No math when you're back", "Who paid what and who owes whom, every entry adds up."),
    ]

    var body: some View {
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let screen = CGSize(width: geo.size.width + insets.leading + insets.trailing, height: geo.size.height + insets.top + insets.bottom)
            let spread = StorySpread(size: screen, fold: fold.region)
            let metrics = StoryMetrics(size: screen, spread: false)
            let unit = metrics.unit
            let width = geo.size.width
            let pageX = spread.map { $0.pageX - insets.leading } ?? 0
            let progress = width > 0 ? offset / width : 0
            let tilt = min(max(progress - CGFloat(story.count - 1), 0), 1)
            // Lift the scene on short windows (Duo's outer display) so the tallest caption still fits above the controls.
            let horizonLimit = screen.height - (fold.restingBottomInset ?? insets.bottom) - Self.controlsHeight - Spacing.s - (captionHeights.values.max() ?? 0) - 96 * unit
            let horizon = min(metrics.horizon, horizonLimit)
            let foldBottom = fold.region.flatMap { $0.width > $0.height ? $0.maxY - insets.top : nil } ?? 0
            // Leave room for the foreground after the scene moves up on the last page, and keep the form off a horizontal fold.
            let welcomeTop = spread == nil ? max(horizon - insets.top - (200 - 64) * unit + Spacing.m, foldBottom) : 0
            let captionTop = spread == nil ? horizon - insets.top + 96 * unit : nil
            ZStack(alignment: .bottom) {
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(story.indices, id: \.self) { index in
                            caption(index, distance: abs(progress - CGFloat(index)), top: captionTop, pageX: pageX)
                                .offset(x: spread == nil ? 0 : (progress - CGFloat(index)) * width)
                                .frame(width: width)
                                .id(index)
                        }
                        WelcomeView(name: name, avatar: avatar, top: welcomeTop, height: geo.size.height, centered: spread != nil,
                                    focusesName: focusesName, onChoose: handOff, onPickAvatar: onPickAvatar)
                            .padding(.leading, pageX)
                            .frame(width: width)
                            .offset(x: -(1 - tilt) * width, y: spread == nil ? (1 - tilt) * geo.size.height : 0)
                            .opacity(spread == nil ? (tilt > 0 ? 1 : 0) : tilt)
                            .id(story.count)
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $page)
                .scrollIndicators(.hidden)
                .scrollEdgeEffectHidden(true, for: .top)
                .scrollDismissesKeyboard(.interactively)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { old, new in
                    offset = new
                    if abs(new - old) > 0.5 { facingLeft = new < old }
                }
                .onScrollPhaseChange { _, phase in
                    walking = phase.isScrolling
                    if phase == .idle { settle(on: width > 0 ? Int((offset / width).rounded()) : 0) } else { beat = nil }
                }
                if tilt < 0.25 {
                    controls(current: Int(progress.rounded()), pageX: pageX)
                        .opacity(1 - tilt * 4)
                }
            }
            .background {
                OnboardingScene(progress: progress, last: story.count - 1, walking: walking, facingLeft: facingLeft, entered: entered,
                                beat: beat, animatedBeat: animatedBeat, spread: spread != nil, horizonLimit: spread == nil ? horizonLimit : .infinity)
                    .frame(width: spread?.sceneWidth ?? screen.width)
                    .clipped()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .ignoresSafeArea()
            }
            .opacity(exit.showsOnboarding ? 1 : 0)
            .overlay {
                if exit != .none {
                    OnboardingSplash(name: welcomedName, leading: spread?.pageX ?? 0, trailing: spread == nil ? 0 : insets.trailing)
                        .opacity(exit == .revealing ? 0 : 1)
                        .transition(.opacity)
                }
            }
        }
        .background(Color.pageBackground.opacity(exit.showsOnboarding ? 1 : 0))
        .sensoryFeedback(.selection, trigger: page)
        .onAppear { entered = true }
        .task {
            guard startPage > 0 else { return }
            page = startPage
            try? await Task.sleep(for: .milliseconds(500))
            settle(on: startPage)
        }
    }

    private func handOff(_ choice: WelcomeView.Choice, _ name: String, _ avatar: String?) throws {
        try onChoose(choice, name, avatar)
        welcomedName = name
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            await animate(.easeOut(duration: 0.22)) { exit = .covering }
            exit = .covered
            try? await Task.sleep(for: .milliseconds(800))
            await animate(.easeOut(duration: 0.32)) { exit = .revealing }
            onFinished()
        }
    }

    private func animate(_ animation: Animation, _ change: () -> Void) async {
        await withCheckedContinuation { done in
            withAnimation(animation, completionCriteria: .removed, change) { done.resume() }
        }
    }

    private func settle(on index: Int) {
        guard index < story.count else { return }
        animatedBeat = !played.contains(index)
        played.insert(index)
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            if !walking { beat = index }
        }
    }

    private func caption(_ index: Int, distance: CGFloat, top: CGFloat?, pageX: CGFloat) -> some View {
        let text = VStack(alignment: .leading, spacing: Spacing.m) {
            Text(story[index].title)
                .font(.system(.title, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(story[index].detail)
                .foregroundStyle(.secondary)
                .lineSpacing(4)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 440, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { captionHeights[index] = $0 }
        return Group {
            if let top {
                // The caption keeps its spot under the scene unless that would run it into the dots and Next; then it moves up.
                VStack(spacing: 0) {
                    Spacer(minLength: 0).frame(maxHeight: top).layoutPriority(1)
                    text
                    Spacer(minLength: Self.controlsHeight + Spacing.s)
                }
            } else {
                text.frame(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, alignment: top == nil ? .leading : .center)
        .padding(.horizontal, Spacing.xl + Spacing.s)
        .padding(.leading, pageX)
        .opacity(1 - min(distance / 0.35, 1))
        .accessibilityElement(children: .combine)
    }

    private func controls(current: Int, pageX: CGFloat) -> some View {
        VStack(spacing: Spacing.xl) {
            HStack(spacing: 6) {
                ForEach(story.indices, id: \.self) { index in
                    Capsule()
                        .fill(index == current ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: index == current ? 22 : 7, height: 7)
                }
            }
            .animation(.spring(duration: 0.42, bounce: 0.35), value: current)
            .accessibilityHidden(true)
            Button { go(to: min(current + 1, story.count)) } label: {
                Text("Next").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .accessibilityIdentifier("onboarding-next")
        }
        .frame(maxWidth: 440)
        .padding(.horizontal, Spacing.xl)
        .padding(.leading, pageX)
        .padding(.bottom, Spacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .overlay(alignment: .topTrailing) {
            Button("Skip") { go(to: story.count) }
                .buttonStyle(.glass)
                .padding(Spacing.l)
                .accessibilityIdentifier("onboarding-skip")
        }
    }

    private func go(to target: Int) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.9, bounce: 0.1)) { page = target }
    }
}
