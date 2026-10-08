import LedgerDomain
import SwiftUI

struct TrailReplayView: View {
    let trip: TrailTrip
    var summary: @MainActor () -> RecapSummary = { RecapSummary() }
    @State private var playback: TrailPlayback
    @State private var recap: RecapRequest?
    @AppStorage("trail.lineStyle") private var style = TrailLineStyle.solid
    @AppStorage("trail.motion") private var motion = TrailMotion.drawOn
    @Environment(\.dismiss) private var dismiss
    @Environment(\.trailPro) private var pro

    init(trip: TrailTrip, summary: @escaping @MainActor () -> RecapSummary = { RecapSummary() }) {
        self.trip = trip
        self.summary = summary
        _playback = State(initialValue: TrailPlayback(trip: trip))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            TrailPlaybackMap(playback: playback, style: style.available(pro: pro), follows: motion.available(pro: pro) == .follow,
                             insets: UIEdgeInsets(top: 120, left: 40, bottom: 340, right: 40))
                .ignoresSafeArea()
            TrailReplayPanel(trip: trip, playback: playback)
        }
        .overlay(alignment: .top) { topBar }
        .background(Color.pageBackground)
        .onAppear {
            playback.motion = motion.available(pro: pro)
            playback.play()
        }
        .onDisappear { playback.pause() }
        .onChange(of: motion) { playback.motion = motion.available(pro: pro) }
        .sheet(item: $recap, onDismiss: { playback.play() }) { request in
            RecapVideoSheet(trip: trip, summary: request.summary, style: style.available(pro: pro), pro: pro)
        }
    }

    private var topBar: some View {
        HStack(spacing: Spacing.s) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 28, height: 28)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Close")
            Spacer()
            Button {
                playback.pause()
                recap = RecapRequest(summary: summary())
            } label: {
                Image(systemName: "film").font(.body.weight(.semibold)).frame(width: 28, height: 28)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Make Recap Video")
            .accessibilityIdentifier("trail-replay-recap")
            TrailStyleMenu(style: $style, motion: $motion)
        }
        .overlay {
            Text(trip.title)
                .font(.headline)
                .lineLimit(1)
                .padding(.horizontal, Spacing.l).padding(.vertical, Spacing.s)
                .glassEffect()
                .padding(.horizontal, 96)
        }
        .padding(.horizontal, Spacing.l)
    }
}

private struct RecapRequest: Identifiable {
    let id = UUID()
    var summary: RecapSummary
}

private struct TrailReplayPanel: View {
    let trip: TrailTrip
    let playback: TrailPlayback

    var body: some View {
        let day = playback.dayIndex
        return VStack(alignment: .leading, spacing: Spacing.l) {
            HStack(alignment: .firstTextBaseline) {
                Text("Day \(day + 1) · \(trip.dayTitle(trip.days[day]))").font(.headline)
                Spacer()
                Text(trip.clock(playback.headTime))
                    .font(.system(.headline, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            TrailScrubber(playback: playback)
            TrailReplayControls(playback: playback)
            now
        }
        .padding(.horizontal, Spacing.l)
        .padding(.top, Spacing.l)
        .padding(.bottom, Spacing.s)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                .fill(Color.cardBackground)
                .shadow(color: .black.opacity(0.08), radius: 16, y: -4)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    @ViewBuilder private var now: some View {
        Group {
            if let expense = playback.currentExpense {
                TrailExpenseRow(trip: trip, expense: expense)
            } else if let stay = playback.currentStay {
                TileRow(trip.stopName(stay.latitude, stay.longitude),
                        subtitle: String(localized: "Stayed \(TrailTrip.duration(stay.duration))"), symbol: "mappin.and.ellipse", color: .kin)
            } else {
                TileRow(String(localized: "On the move"), subtitle: trip.dayTitle(trip.days[playback.dayIndex]), symbol: "figure.walk", color: .kin)
            }
        }
        .padding(Spacing.m)
        .frame(height: 64)
        .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .animation(.snappy, value: playback.currentExpense?.id)
    }
}

private struct TrailReplayControls: View {
    let playback: TrailPlayback

    var body: some View {
        ZStack {
            HStack(spacing: Spacing.xl) {
                Button { playback.skip(forward: false) } label: {
                    Image(systemName: "backward.end.fill").font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Previous Stop")
                Button { playback.toggle() } label: {
                    PlayPauseIcon(playing: playback.isPlaying).frame(width: 20, height: 22).frame(width: 44, height: 44)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")
                .accessibilityIdentifier("trail-replay-play")
                Button { playback.skip(forward: true) } label: {
                    Image(systemName: "forward.end.fill").font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Next Stop")
            }
            .tint(.primary)
            HStack {
                Menu {
                    Picker("Speed", selection: Bindable(playback).speed) {
                        ForEach(TrailPlayback.speeds, id: \.self) { Text(Self.speedLabel($0)).tag($0) }
                    }
                } label: {
                    Text(Self.speedLabel(playback.speed)).monospacedDigit()
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .tint(.secondary)
                Spacer()
            }
        }
    }

    private static func speedLabel(_ speed: Double) -> String {
        "\(speed.formatted(.number.precision(.fractionLength(0...1))))×"
    }
}

struct TrailExpenseRow: View {
    let trip: TrailTrip
    let expense: TrailExpense

    var body: some View {
        HStack(spacing: Spacing.m) {
            IconTile(symbol: CategoryStyle.symbol(for: expense.category), color: Color(uiColor: CategoryStyle.color(for: expense.category)))
            VStack(alignment: .leading, spacing: 2) {
                Text(expense.title).font(.body.weight(.medium)).lineLimit(1)
                Text("\(trip.clock(expense.at)) · \(expense.payer) paid").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Spacing.s)
            Text(expense.amount).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
        }
    }
}

struct TrailStyleMenu: View {
    @Binding var style: TrailLineStyle
    @Binding var motion: TrailMotion
    @Environment(\.trailPro) private var pro
    @State private var paywall = false

    var body: some View {
        Menu {
            Picker("Line", selection: Binding(get: { style.available(pro: pro) }, set: { option in pick(option.isPro) { style = option } })) {
                ForEach(TrailLineStyle.allCases) { option(option: $0.title, locked: $0.isPro).tag($0) }
            }
            Picker("Motion", selection: Binding(get: { motion.available(pro: pro) }, set: { option in pick(option.isPro) { motion = option } })) {
                ForEach(TrailMotion.allCases) { option(option: $0.title, locked: $0.isPro).tag($0) }
            }
        } label: {
            Image(systemName: "scribble.variable").font(.body.weight(.semibold)).frame(width: 28, height: 28)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel("Line and Motion")
        .sheet(isPresented: $paywall) { PaywallSheet(context: .trailStyle) }
    }

    private func pick(_ locked: Bool, apply: () -> Void) {
        if locked && !pro { paywall = true } else { apply() }
    }

    @ViewBuilder private func option(option title: String, locked: Bool) -> some View {
        if locked && !pro { Label(title, systemImage: "lock") } else { Text(title) }
    }
}
