import SwiftUI

struct OnboardingView: View {
    private enum Exit {
        case none, covering, covered, revealing
        var showsOnboarding: Bool { self == .none || self == .covering }
    }

    var name: String
    var avatar: String?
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
            let width = geo.size.width
            let progress = width > 0 ? offset / width : 0
            let tilt = min(max(progress - CGFloat(story.count - 1), 0), 1)
            // Leave room for the foreground after the scene moves up on the last page.
            let welcomeTop = (geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom) * 0.56
                - geo.safeAreaInsets.top - (200 - 64) * width / 390 + Spacing.m
            let captionTop = (geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom) * 0.56 - geo.safeAreaInsets.top + 96 * width / 390
            ZStack(alignment: .bottom) {
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(story.indices, id: \.self) { index in
                            caption(index, distance: abs(progress - CGFloat(index)), top: captionTop)
                                .frame(width: width)
                                .id(index)
                        }
                        WelcomeView(name: name, avatar: avatar, top: welcomeTop, height: geo.size.height, onChoose: handOff, onPickAvatar: onPickAvatar)
                            .frame(width: width)
                            .offset(x: -(1 - tilt) * width, y: (1 - tilt) * geo.size.height)
                            .opacity(tilt > 0 ? 1 : 0)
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
                    if phase == .idle { settle(on: Int(progress.rounded())) } else { beat = nil }
                }
                if tilt < 0.25 {
                    controls(current: Int(progress.rounded()))
                        .opacity(1 - tilt * 4)
                }
            }
            .background {
                OnboardingScene(progress: progress, last: story.count - 1, walking: walking, facingLeft: facingLeft, entered: entered, beat: beat, animatedBeat: animatedBeat)
                    .ignoresSafeArea()
            }
            .opacity(exit.showsOnboarding ? 1 : 0)
        }
        .background(Color.pageBackground.opacity(exit.showsOnboarding ? 1 : 0))
        .overlay {
            if exit != .none {
                OnboardingSplash(name: welcomedName)
                    .opacity(exit == .revealing ? 0 : 1)
                    .transition(.opacity)
            }
        }
        .sensoryFeedback(.selection, trigger: page)
        .onAppear { entered = true }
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

    private func caption(_ index: Int, distance: CGFloat, top: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(story[index].title)
                .font(.system(.title, design: .rounded, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(story[index].detail)
                .foregroundStyle(.secondary)
                .lineSpacing(4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, Spacing.xl + Spacing.s)
        .padding(.top, top)
        .opacity(1 - min(distance / 0.35, 1))
        .accessibilityElement(children: .combine)
    }

    private func controls(current: Int) -> some View {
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
        .padding(.horizontal, Spacing.xl)
        .padding(.bottom, Spacing.l)
        .frame(maxHeight: .infinity, alignment: .bottom)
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
