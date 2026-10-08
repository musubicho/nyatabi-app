import SwiftUI

struct OnboardingAvatar: View {
    var body: some View {
        Image("avatar-onigiri")
            .resizable().scaledToFit()
            .frame(width: 30, height: 30)
            .background(Color.cardBackground, in: Circle())
    }
}

struct PlanBeat: View {
    var animated: Bool
    var size: CGSize
    var horizon: CGFloat

    @State private var shown = 0

    var body: some View {
        VStack(alignment: .trailing, spacing: Spacing.m) {
            UserBubble(text: "Kyoto for 3 days — Fushimi Inari on day 2")
                .appear(shown >= 1)
            HStack(alignment: .top, spacing: Spacing.s) {
                OnboardingAvatar()
                ZStack(alignment: .topLeading) {
                    TypingBubble().opacity(shown == 2 ? 1 : 0)
                    card.appear(shown >= 3)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.top, horizon * 0.27)
        .frame(width: size.width, height: size.height, alignment: .top)
        .task {
            guard animated else { shown = 6; return }
            for (step, delay) in [0.3, 0.55, 0.9, 0.25, 0.15, 0.15].enumerated() {
                try? await Task.sleep(for: .seconds(delay))
                withAnimation(.spring(duration: 0.45, bounce: 0.3)) { shown = step + 1 }
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Plan suggestion").font(.caption).foregroundStyle(.secondary)
                Text("Kyoto, 3 days").font(.body.weight(.semibold))
            }
            day("D1", "Kiyomizu-dera · Gion").appear(shown >= 4)
            day("D2", "Fushimi Inari · Nishiki Market").appear(shown >= 5)
            HStack(spacing: Spacing.m) {
                IconTile(symbol: "bed.double.fill", color: .kin)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Hotel from your screenshot").font(.subheadline)
                    Text("Oct 12 – 15").font(.caption).foregroundStyle(.secondary)
                }
            }
            .appear(shown >= 6)
        }
        .padding(Spacing.m + 2)
        .frame(width: 252, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 14, y: 8)
    }

    private func day(_ label: String, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: Spacing.m) {
            Text(verbatim: label)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            Text(title).font(.subheadline)
        }
    }
}

struct TalkBeat: View {
    var animated: Bool
    var size: CGSize
    var horizon: CGFloat

    @State private var shown = 0

    private var split: Bool { shown >= 3 }

    var body: some View {
        VStack(alignment: .trailing, spacing: Spacing.m) {
            HStack(alignment: .top, spacing: Spacing.s) {
                OnboardingAvatar()
                card.appear(shown >= 1)
                Spacer(minLength: 0)
            }
            UserBubble(text: "Only Ken and I had the drinks")
                .appear(shown >= 2)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.top, horizon * 0.27)
        .frame(width: size.width, height: size.height, alignment: .top)
        .task {
            guard animated else { shown = 4; return }
            for (step, delay) in [0.3, 0.7, 1.1, 0.35].enumerated() {
                try? await Task.sleep(for: .seconds(delay))
                withAnimation(.spring(duration: 0.5, bounce: 0.3)) { shown = step + 1 }
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(alignment: .firstTextBaseline) {
                Text("Yakiniku Hiro").font(.subheadline.weight(.semibold))
                Spacer()
                Text(yen(18420))
                    .font(.system(.body, design: .rounded, weight: .semibold))
                    .monospacedDigit()
            }
            Grid(horizontalSpacing: Spacing.m, verticalSpacing: Spacing.s) {
                GridRow {
                    share("avatar-neko", "You", split ? 5955 : 4605, highlighted: split)
                    share("avatar-usagi", "Ken", split ? 5955 : 4605, highlighted: split)
                }
                GridRow {
                    share("avatar-tanuki", "Aya", split ? 3255 : 4605, highlighted: false)
                    share("avatar-shiba", "Rin", split ? 3255 : 4605, highlighted: false)
                }
            }
            Label(String(localized: "Drinks \(yen(5400)) · only 2"), musubi: "wineglass.fill", size: 14, monochrome: true)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.kin)
                .padding(.horizontal, Spacing.s + 2)
                .padding(.vertical, Spacing.xs)
                .background(Color.kin.opacity(0.14), in: Capsule())
                .scaleEffect(shown >= 4 ? 1 : 0.6, anchor: .leading)
                .opacity(shown >= 4 ? 1 : 0)
        }
        .padding(Spacing.m + 2)
        .frame(width: 270, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 14, y: 8)
    }

    private func share(_ avatar: String, _ name: LocalizedStringKey, _ amount: Int, highlighted: Bool) -> some View {
        HStack(spacing: Spacing.s) {
            Image(avatar).resizable().scaledToFit().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.caption2).foregroundStyle(.secondary)
                Text(yen(amount))
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(highlighted ? Color.accentColor : .primary)
                    .contentTransition(.numericText(value: Double(amount)))
            }
            Spacer(minLength: 0)
        }
    }
}

private struct UserBubble: View {
    var text: LocalizedStringKey

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.white)
            .padding(.horizontal, Spacing.m + 2)
            .padding(.vertical, Spacing.s + 2)
            .background(Color.accentColor, in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18, bottomTrailingRadius: 4, topTrailingRadius: 18, style: .continuous))
            .frame(maxWidth: 260, alignment: .trailing)
    }
}

private extension View {
    func appear(_ visible: Bool) -> some View {
        scaleEffect(visible ? 1 : 0.9, anchor: .top)
            .offset(y: visible ? 0 : 8)
            .opacity(visible ? 1 : 0)
    }
}
