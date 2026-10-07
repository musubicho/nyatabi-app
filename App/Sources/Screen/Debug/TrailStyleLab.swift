import SwiftUI

struct TrailStyleLab: View {
    let trip: TrailTrip
    @State private var playback: TrailPlayback
    @State private var comparing = false
    @State private var showsRemaining = true
    @AppStorage("trail.lineStyle") private var style = TrailLineStyle.solid
    @AppStorage("trail.motion") private var motion = TrailMotion.drawOn
    @Environment(\.trailPro) private var pro
    @State private var paywall = false

    init(trip: TrailTrip) {
        self.trip = trip
        _playback = State(initialValue: TrailPlayback(trip: trip))
    }

    var body: some View {
        VStack(spacing: 0) {
            if comparing {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: Spacing.s), GridItem(.flexible(), spacing: Spacing.s)], spacing: Spacing.s) {
                        ForEach(TrailLineStyle.allCases) { option in
                            Button {
                                pick(option.isPro) {
                                    style = option
                                    comparing = false
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: Spacing.xs) {
                                    map(option, insets: 20).frame(height: 210).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    HStack(spacing: Spacing.xs) {
                                        Text(option.title).font(.footnote.weight(.medium)).foregroundStyle(option == style ? Color.accentColor : .primary)
                                        if option.isPro { TrailProBadge() }
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(Spacing.m)
                }
            } else {
                map(style.available(pro: pro), insets: 40)
            }
            controls
        }
        .background(Color.pageBackground)
        .sheet(isPresented: $paywall) { PaywallSheet(context: .trailStyle) }
        .onAppear {
            playback.motion = motion.available(pro: pro)
            playback.play()
        }
        .onDisappear { playback.pause() }
        .onChange(of: motion) {
            playback.motion = motion.available(pro: pro)
            playback.seek(0)
            playback.play()
        }
    }

    private func map(_ option: TrailLineStyle, insets: CGFloat) -> some View {
        TrailPlaybackMap(playback: playback, style: option, showsRemaining: showsRemaining, follows: motion.available(pro: pro) == .follow,
                         interactive: !comparing, insets: UIEdgeInsets(top: insets, left: insets, bottom: insets, right: insets))
            .allowsHitTesting(!comparing)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Picker(selection: $comparing) {
                Text("One Line").tag(false)
                Text("Compare All").tag(true)
            } label: {
                EmptyView()
            }
            .pickerStyle(.segmented)
            if !comparing {
                chips(TrailLineStyle.allCases, selected: style.available(pro: pro), title: \.title, locked: \.isPro) { option in pick(option.isPro) { style = option } }
            }
            chips(TrailMotion.allCases, selected: motion.available(pro: pro), title: \.title, locked: \.isPro) { option in pick(option.isPro) { motion = option } }
            Text(motion.available(pro: pro).detail).font(.footnote).foregroundStyle(.secondary)
            Toggle("Show the route still ahead", isOn: $showsRemaining).font(.subheadline)
            TrailLabTransport(playback: playback)
        }
        .padding(Spacing.l)
        .background(Color.cardBackground.ignoresSafeArea(edges: .bottom))
    }

    private func pick(_ locked: Bool, apply: () -> Void) {
        if locked && !pro { paywall = true } else { apply() }
    }

    private func chips<Item: Hashable>(_ items: [Item], selected: Item, title: KeyPath<Item, String>, locked: KeyPath<Item, Bool>,
                                       pick: @escaping (Item) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.s) {
                ForEach(items, id: \.self) { item in
                    let label = Label(item[keyPath: title], systemImage: "lock").labelStyle(TrailLockLabelStyle(locked: item[keyPath: locked] && !pro))
                    if item == selected {
                        Button { pick(item) } label: { label }.buttonStyle(.borderedProminent)
                    } else {
                        Button { pick(item) } label: { label }.buttonStyle(.bordered).tint(.primary)
                    }
                }
            }
            .buttonBorderShape(.capsule)
            .controlSize(.small)
        }
    }
}

private struct TrailLabTransport: View {
    let playback: TrailPlayback

    var body: some View {
        HStack(spacing: Spacing.m) {
            Button { playback.toggle() } label: {
                PlayPauseIcon(playing: playback.isPlaying).frame(width: 16, height: 18)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.circle)
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
            Slider(value: Binding(get: { playback.progress }, set: { playback.pause(); playback.seek($0) }))
            Menu {
                Picker("Speed", selection: Bindable(playback).speed) {
                    ForEach(TrailPlayback.speeds, id: \.self) { Text(verbatim: "\($0.formatted())×").tag($0) }
                }
            } label: {
                Text(verbatim: "\(playback.speed.formatted())×").monospacedDigit()
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .tint(.secondary)
        }
    }
}

private struct TrailLockLabelStyle: LabelStyle {
    var locked: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Spacing.xs) {
            configuration.title
            if locked { configuration.icon.font(.caption2).foregroundStyle(.secondary) }
        }
    }
}
