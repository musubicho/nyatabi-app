import LedgerDomain
import SwiftUI

struct AlternativeSummaryRowView: View {
    var alternatives: [PlanAlternative]
    var expanded: Bool

    var body: some View {
        HStack(spacing: Spacing.s - 2) {
            MusubiIcon(symbol: "arrow.2.squarepath", size: 15).frame(width: 16, height: 16).accessibilityHidden(true)
            Text(label).font(.footnote.weight(.medium)).foregroundStyle(Color.kin).lineLimit(1)
            Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Color.kin)
            Spacer(minLength: 0)
        }
        .padding(.leading, PlanTile.width + Spacing.m)
        .alignmentGuide(.listRowSeparatorLeading) { _ in PlanTile.width + Spacing.m }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(expanded ? Text("Hides the backups") : Text("Shows the backups"))
        .accessibilityIdentifier("journey-alternatives")
    }

    private var label: String {
        guard let first = alternatives.first else { return "" }
        if alternatives.count > 1 { return String(localized: "Backup · \(first.title) and \(alternatives.count - 1) more") }
        return String(localized: "Backup · \(first.title)") + (Self.reason(first).map { " · \($0)" } ?? "")
    }

    static func reason(_ alternative: PlanAlternative) -> String? {
        if alternative.swapReason == .rain { return String(localized: "Swapped out for rain") }
        return alternative.note?.split(whereSeparator: \.isNewline).first.map(String.init)
    }
}

struct AlternativeRowView: View {
    var alternative: PlanAlternative
    var places: [EntityID: Place]
    var readOnly: Bool
    var onSwap: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.m) {
            PlanTile(kind: alternative.kind, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(alternative.title).font(.subheadline.weight(.medium)).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Spacing.xs)
            if !readOnly {
                Button(action: onSwap) { Text(alternative.swappedAt == nil ? "Switch" : "Switch Back") }
                    .buttonStyle(.capsule(.tint)).controlSize(.small)
                    .accessibilityIdentifier("journey-alternative-swap")
            }
        }
        .padding(.leading, PlanTile.width + Spacing.m)
        .alignmentGuide(.listRowSeparatorLeading) { _ in PlanTile.width + Spacing.m }
        .accessibilityIdentifier("journey-alternative")
    }

    private var detail: String {
        let time = [alternative.startTime, alternative.endTime].compactMap { $0 }.joined(separator: " – ")
        let place = alternative.placeId.flatMap { places[$0] }.map(PlanRowView.name)
        return [time.isEmpty ? nil : time, PlanStyle.label(for: alternative.kind), place, AlternativeSummaryRowView.reason(alternative)]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
