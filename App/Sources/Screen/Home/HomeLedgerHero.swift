import LedgerDomain
import SwiftUI

struct HomeLedgerHero: View {
    var row: HomeRow

    var body: some View {
        HStack(alignment: .bottom, spacing: Spacing.l) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Spent this month").font(.caption).foregroundStyle(.secondary)
                Text(row.month.formatted).font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("hero-month")
            if let net = row.net, net.minor != 0 {
                HomeHeroView.stat(net.minor > 0 ? String(localized: "You're owed") : String(localized: "You owe"), Money(minor: abs(net.minor), currency: net.currency).formatted,
                                  detail: nil, tint: row.tone.tint)
                    .fixedSize()
            }
        }
        if row.month.minor > 0, !row.monthShares.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.s) {
                shareBar
                Text(legend).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
        } else {
            Text("Say an expense below, like “lunch 35”, or snap a receipt.").font(.footnote).foregroundStyle(.secondary)
        }
        if !row.todayItems.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("Today").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(Array(row.todayItems.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: Spacing.s) {
                        Text(item.merchant).font(.subheadline).lineLimit(1)
                        Spacer(minLength: Spacing.s)
                        Text(item.amount.formatted).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, Spacing.m)
            .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
        }
    }

    private var sharesTotal: Int64 { row.monthShares.reduce(0) { $0 + $1.amount.minor } }

    private var shareBar: some View {
        GeometryReader { proxy in
            let gaps = CGFloat(row.monthShares.count - 1) * 2
            HStack(spacing: 2) {
                ForEach(Array(row.monthShares.enumerated()), id: \.offset) { _, share in
                    color(share).frame(width: max(0, (proxy.size.width - gaps) * fraction(share)))
                }
            }
        }
        .frame(height: 8)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private var legend: String {
        row.monthShares.map { "\(CategoryPresets.displayName(for: $0.category) ?? $0.category) \(Double(fraction($0)).formatted(.percent.precision(.fractionLength(0))))" }.joined(separator: " · ")
    }

    private func fraction(_ share: HomeRow.Share) -> CGFloat {
        sharesTotal > 0 ? CGFloat(share.amount.minor) / CGFloat(sharesTotal) : 0
    }

    private func color(_ share: HomeRow.Share) -> Color {
        share.isRest ? Color(uiColor: .tertiaryLabel) : Color(uiColor: CategoryStyle.color(for: share.category))
    }
}

struct HomeTripPrompt: View {
    var onAsk: () -> Void
    var onManual: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.s) {
                title
                Spacer(minLength: Spacing.s)
                buttons
            }
            VStack(alignment: .leading, spacing: Spacing.s) {
                title
                HStack(spacing: Spacing.s) { buttons }
            }
            .padding(.vertical, Spacing.m)
        }
        .font(.subheadline.weight(.semibold))
        .buttonBorderShape(.capsule)
        .lineLimit(1)
        .padding(.horizontal, Spacing.l)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .padding(.top, Spacing.s)
    }

    private var title: some View {
        Text("Going somewhere?").font(.body.weight(.medium))
    }

    @ViewBuilder private var buttons: some View {
        Button("Tell Me Where", action: onAsk).buttonStyle(.glassProminent).accessibilityIdentifier("home-prompt-ask")
        Button("Fill It In Myself", action: onManual).buttonStyle(.glass).tint(.primary).accessibilityIdentifier("home-prompt-manual")
    }
}
