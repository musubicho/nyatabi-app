import SwiftUI

struct OnboardingBeat: View {
    var page: Int
    var animated: Bool
    var size: CGSize
    var unit: CGFloat
    var horizon: CGFloat

    var body: some View {
        switch page {
        case 1: PlanBeat(animated: animated, size: size, horizon: horizon)
        case 2: ReceiptBeat(animated: animated, size: size, unit: unit, horizon: horizon)
        case 3: TalkBeat(animated: animated, size: size, horizon: horizon)
        case 4: FootprintBeat(animated: animated, size: size, unit: unit, horizon: horizon)
        case 5: SettleBeat(animated: animated, size: size, unit: unit, horizon: horizon)
        default: EmptyView()
        }
    }
}

func yen(_ amount: Int) -> String {
    "¥" + amount.formatted()
}

private struct ReceiptBeat: View {
    var animated: Bool
    var size: CGSize
    var unit: CGFloat
    var horizon: CGFloat

    @State private var chip = false
    @State private var pulse = false
    @State private var flight = 0.0
    @State private var amount = 0
    @State private var recorded = false

    var body: some View {
        let chipCenter = CGPoint(x: 100 * unit, y: 104 * unit)
        let paw = CGPoint(x: size.width / 2 + 17 * unit, y: horizon + 6 * unit)
        ZStack(alignment: .topLeading) {
            HStack(spacing: Spacing.m) {
                IconTile(symbol: "doc.text", color: .accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tokyo, 5 days").font(.caption).foregroundStyle(.secondary)
                    Text(yen(amount))
                        .font(.system(.body, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(amount)))
                }
            }
            .padding(.vertical, Spacing.s)
            .padding(.leading, Spacing.s)
            .padding(.trailing, Spacing.l)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            .shadow(color: .black.opacity(0.1), radius: 12, y: 6)
            .scaleEffect(chip ? (pulse ? 1.07 : 1) : 0.4)
            .opacity(chip ? 1 : 0)
            .position(chipCenter)
            RecordedPill()
                .scaleEffect(recorded ? 1 : 0.6, anchor: .leading)
                .opacity(recorded ? 1 : 0)
                .position(x: chipCenter.x + 8 * unit, y: chipCenter.y + 62 * unit)
            Image("state-receipt")
                .resizable().scaledToFit()
                .frame(width: 64 * unit)
                .modifier(Flight(t: flight, from: paw, to: chipCenter))
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .task {
            guard animated else {
                chip = true
                flight = 1
                amount = 1280
                recorded = true
                return
            }
            withAnimation(.spring(duration: 0.48, bounce: 0.4).delay(0.3)) { chip = true }
            withAnimation(.linear(duration: 0.82).delay(1.05)) { flight = 1 }
            try? await Task.sleep(for: .seconds(1.9))
            withAnimation(.spring(duration: 0.42, bounce: 0.5)) { amount = 1280 }
            withAnimation(.easeOut(duration: 0.18)) { pulse = true }
            try? await Task.sleep(for: .seconds(0.18))
            withAnimation(.spring(duration: 0.3)) { pulse = false }
            try? await Task.sleep(for: .seconds(0.35))
            withAnimation(.spring(duration: 0.45, bounce: 0.35)) { recorded = true }
        }
    }
}

private struct Flight: ViewModifier, Animatable {
    var t: Double
    var from: CGPoint
    var to: CGPoint

    nonisolated var animatableData: Double {
        get { t }
        set { t = newValue }
    }

    func body(content: Content) -> some View {
        let x = from.x + (to.x - from.x) * t * t
        let y = from.y + (to.y - from.y) * (1 - (1 - t) * (1 - t))
        content
            .scaleEffect(1 - 0.65 * t)
            .rotationEffect(.degrees(-14 + 24 * t))
            .opacity(t <= 0 || t >= 1 ? 0 : 1)
            .position(x: x, y: y)
    }
}

private struct SettleBeat: View {
    var animated: Bool
    var size: CGSize
    var unit: CGFloat
    var horizon: CGFloat

    @State private var shown = 0
    @State private var stamped = false

    private let avatars = ["avatar-neko", "avatar-usagi", "avatar-tanuki", "avatar-shiba"]

    var body: some View {
        let center = CGPoint(x: size.width / 2, y: horizon * 0.5)
        let spots = [CGPoint(x: -125, y: -78), CGPoint(x: 125, y: -78), CGPoint(x: -125, y: 78), CGPoint(x: 125, y: 78)]
            .map { CGPoint(x: center.x + $0.x * unit, y: center.y + $0.y * unit) }
        ZStack(alignment: .topLeading) {
            Path { path in
                for spot in spots {
                    path.move(to: spot)
                    path.addLine(to: CGPoint(x: center.x + (spot.x - center.x) * 0.45, y: center.y + (spot.y - center.y) * 0.45))
                }
            }
            .trim(from: 0, to: shown > avatars.count ? 1 : 0)
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            bill
                .scaleEffect(shown > 0 ? 1 : 0.4)
                .opacity(shown > 0 ? 1 : 0)
                .overlay(alignment: .topTrailing) { stamp.offset(x: 14, y: -16) }
                .position(center)
            ForEach(avatars.indices, id: \.self) { index in
                Image(avatars[index])
                    .resizable().scaledToFit()
                    .frame(width: 60 * unit, height: 60 * unit)
                    .background(Color.cardBackground, in: Circle())
                    .scaleEffect(shown > index ? 1 : 0.4)
                    .opacity(shown > index ? 1 : 0)
                    .position(spots[index])
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .sensoryFeedback(.impact(flexibility: .rigid), trigger: stamped) { _, new in new && animated }
        .task {
            guard animated else {
                shown = avatars.count + 1
                stamped = true
                return
            }
            for step in 1...avatars.count {
                try? await Task.sleep(for: .seconds(step == 1 ? 0.7 : 0.08))
                withAnimation(.spring(duration: 0.52, bounce: 0.35)) { shown = step }
            }
            try? await Task.sleep(for: .seconds(0.16))
            withAnimation(.easeOut(duration: 0.6)) { shown = avatars.count + 1 }
            try? await Task.sleep(for: .seconds(0.65))
            withAnimation(.spring(duration: 0.52, bounce: 0.45)) { stamped = true }
        }
    }

    private var bill: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Dinner · Izakaya").font(.caption).foregroundStyle(.secondary)
            Text(yen(8400))
                .font(.system(.title2, design: .rounded, weight: .semibold))
                .monospacedDigit()
            Text("\(yen(2100)) each").font(.caption).foregroundStyle(.secondary)
        }
        .padding(Spacing.m + 2)
        .frame(width: 154, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 14, y: 8)
    }

    private var stamp: some View {
        SettledStamp()
            .background(Color.cardBackground.opacity(0.85), in: Circle())
            .scaleEffect(stamped ? 1 : 2.2)
            .opacity(stamped ? 1 : 0)
    }
}

private struct RecordedPill: View {
    var body: some View {
        HStack(spacing: Spacing.s) {
            OnboardingAvatar()
            HStack(spacing: Spacing.s) {
                Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(Color.matcha)
                Text("Recorded").font(.subheadline)
                Text("Undo")
                    .font(.footnote)
                    .padding(.horizontal, Spacing.m)
                    .padding(.vertical, Spacing.xs)
                    .background(Color.pageBackground, in: Capsule())
            }
            .padding(.leading, Spacing.m)
            .padding(.trailing, Spacing.xs + 2)
            .padding(.vertical, Spacing.xs + 2)
            .background(Color.cardBackground, in: Capsule())
            .shadow(color: .black.opacity(0.1), radius: 10, y: 5)
        }
        .fixedSize()
    }
}
