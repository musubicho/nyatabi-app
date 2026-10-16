import LedgerDomain
import SwiftUI

struct TripTrailCard: View {
    let trip: TrailTrip
    var embedded = false
    var onReplay: () -> Void
    var onDays: () -> Void
    var onShare: (() -> Void)?
    @AppStorage("trail.lineStyle") private var style = TrailLineStyle.solid
    @Environment(\.trailPro) private var pro

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Button(action: onReplay) {
                    TrailMap(trip: trip, frame: TrailFrame(style: style.available(pro: pro)), interactive: false,
                             insets: UIEdgeInsets(top: 24, left: 24, bottom: 56, right: 24))
                        .allowsHitTesting(false)
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
                Button(action: onReplay) {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill").font(.subheadline)
                        Text("Replay")
                    }
                    .foregroundStyle(.white)
                }
                    .buttonStyle(.glassProminent)
                    .padding(Spacing.m)
                    .accessibilityIdentifier("trail-card-replay")
                if let onShare {
                    Button(action: onShare) {
                        HStack(spacing: 6) {
                            Image(musubiGlyph: "square.and.arrow.up", side: 15)
                            Text("Share")
                        }
                    }
                        .buttonStyle(.glass)
                        .padding(Spacing.m)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .accessibilityIdentifier("trail-card-share")
                }
            }
            .frame(height: 200)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: Spacing.radius, bottomLeadingRadius: embedded ? Spacing.radius : 0,
                                              bottomTrailingRadius: embedded ? Spacing.radius : 0, topTrailingRadius: Spacing.radius, style: .continuous))
            HStack(spacing: Spacing.s) {
                stat(trip.checkIns.count.formatted(), String(localized: "Cities"))
                stat(trip.countries.formatted(), String(localized: "Countries"))
                stat((trip.meters / 1_000).formatted(.number.precision(.fractionLength(0))), String(localized: "My km"))
            }
            .padding(.vertical, Spacing.l)
            .padding(.horizontal, inset)
            Divider().padding(.leading, inset)
            Button(action: onDays) {
                TileRow(String(localized: "By Day"), subtitle: String(localized: "\(trip.days.count) days of stops and moves"),
                        symbol: "calendar.day.timeline.left", color: .kin, chevron: true)
            }
            .tint(.primary)
            .padding(.horizontal, inset).padding(.top, Spacing.m).padding(.bottom, embedded ? 0 : Spacing.m)
            .accessibilityIdentifier("trail-card-days")
        }
        .background(embedded ? Color.clear : Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private var inset: CGFloat { embedded ? 0 : Spacing.l }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit()
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
