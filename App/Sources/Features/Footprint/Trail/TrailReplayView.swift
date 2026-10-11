import LedgerDomain
import SwiftUI

struct TrailReplayView: View {
    let trip: TrailTrip
    var summary: @MainActor () -> RecapSummary = { RecapSummary() }
    var onExport: (() -> Void)?
    @State private var playback: TrailPlayback
    @State private var recap: RecapRequest?
    @AppStorage("trail.lineStyle") private var style = TrailLineStyle.solid
    @AppStorage("trail.motion") private var motion = TrailMotion.drawOn
    @Environment(\.dismiss) private var dismiss
    @Environment(\.trailPro) private var pro

    init(trip: TrailTrip, summary: @escaping @MainActor () -> RecapSummary = { RecapSummary() }, onExport: (() -> Void)? = nil) {
        self.trip = trip
        self.summary = summary
        self.onExport = onExport
        _playback = State(initialValue: TrailPlayback(trip: trip))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            TrailPlaybackMap(playback: playback, style: style.available(pro: pro), follows: motion.available(pro: pro) == .follow,
                             insets: UIEdgeInsets(top: 120, left: 40, bottom: 320, right: 40))
                .ignoresSafeArea()
            TrailReplayPanel(trip: trip, playback: playback, onExport: onExport)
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
                Image(musubiGlyph: "film", side: 18).frame(width: 28, height: 28)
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
    var onExport: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            TrailNowRow(trip: trip, playback: playback)
            TrailScrubber(playback: playback)
            TrailReplayControls(playback: playback, onExport: onExport)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.top, Spacing.xl)
        .padding(.bottom, Spacing.s)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                .fill(Color.cardBackground)
                .shadow(color: .black.opacity(0.08), radius: 16, y: -4)
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

private struct TrailNowRow: View {
    let trip: TrailTrip
    let playback: TrailPlayback

    private struct Now {
        var key: String
        var symbol: String
        var color: Color
        var title: String
        var subtitle: String
        var amount: String?
    }

    private var now: Now {
        if let expense = playback.currentExpense {
            return Now(key: "expense-\(expense.id)", symbol: CategoryStyle.symbol(for: expense.category),
                       color: Color(uiColor: CategoryStyle.color(for: expense.category)), title: expense.title,
                       subtitle: String(localized: "\(trip.clock(expense.at)) · \(expense.payer) paid"), amount: expense.amount)
        }
        if let stay = playback.currentStay {
            return Now(key: "stay-\(stay.points.lowerBound)", symbol: "mappin.and.ellipse", color: .kin,
                       title: trip.stopName(stay.latitude, stay.longitude), subtitle: String(localized: "Stayed \(TrailTrip.duration(stay.duration))"))
        }
        let day = playback.dayIndex
        return Now(key: "move-\(day)", symbol: "figure.walk", color: .kin, title: String(localized: "On the move"), subtitle: trip.dayTitle(trip.days[day]))
    }

    var body: some View {
        let now = now
        HStack(spacing: Spacing.m) {
            ZStack {
                ForEach([now.symbol], id: \.self) { symbol in
                    MusubiIcon(symbol: symbol, size: 26)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(now.color)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .frame(width: 48, height: 48)
            .background(MusubiIcon.tileBackground, in: RoundedRectangle(cornerRadius: Spacing.m, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(now.title).font(.title3.weight(.semibold)).lineLimit(1)
                Text(now.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentTransition(.numericText())
            Spacer(minLength: Spacing.s)
            if let amount = now.amount {
                Text(amount)
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(height: 48)
        .animation(.snappy, value: now.key)
        .accessibilityElement(children: .combine)
    }
}

private struct TrailReplayControls: View {
    let playback: TrailPlayback
    var onExport: (() -> Void)?

    var body: some View {
        ZStack {
            HStack(spacing: Spacing.xl) {
                Button { playback.skip(forward: false) } label: {
                    Image(systemName: "backward.end.fill").font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Previous Stop")
                Button { playback.toggle() } label: {
                    PlayPauseIcon(playing: playback.isPlaying).frame(width: 20, height: 22).frame(width: 56, height: 56)
                }
                .buttonStyle(.capsule(.primary, circle: true))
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
                .buttonStyle(.capsule(.neutral))
                .controlSize(.small)
                Spacer()
                if let onExport {
                    Button {
                        playback.pause()
                        onExport()
                    } label: {
                        MusubiIcon(symbol: "square.and.arrow.up", size: 20)
                    }
                    .buttonStyle(.capsule(.kin, circle: true))
                    .accessibilityLabel("Export Track")
                    .accessibilityIdentifier("trail-replay-export")
                }
            }
        }
    }

    private static func speedLabel(_ speed: Double) -> String {
        "\(speed.formatted(.number.precision(.fractionLength(0...1))))×"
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
            Image(musubiGlyph: "scribble.variable", side: 18).frame(width: 28, height: 28)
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
