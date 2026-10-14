import LedgerDomain
import SwiftUI

struct HomeTripPrompt: View {
    var onAsk: (() -> Void)?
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
        if let onAsk {
            Button("Tell Me Where", action: onAsk).buttonStyle(.glassProminent).accessibilityIdentifier("home-prompt-ask")
            Button("Fill It In Myself", action: onManual).buttonStyle(.glass).tint(.primary).accessibilityIdentifier("home-prompt-manual")
        } else {
            Button("Fill It In Myself", action: onManual).buttonStyle(.glassProminent).accessibilityIdentifier("home-prompt-manual")
        }
    }
}
