import LedgerDomain
import SwiftUI

struct InsightsHero: View {
    var insights: FootprintInsights
    var since: Date?
    var showsNew: Bool
    var openCities: () -> Void
    var openCountries: () -> Void

    private var earth: String {
        let laps = insights.meters / 40_075_000
        if laps >= 1 { return String(localized: "≈ \(laps.formatted(.number.precision(.fractionLength(1))))× around the Earth") }
        if laps >= 0.01 { return String(localized: "≈ \(laps.formatted(.percent.precision(.fractionLength(0)))) of the way around the Earth") }
        let marathons = insights.meters / 42_195
        return String(localized: "≈ \(marathons.formatted(.number.precision(.fractionLength(marathons < 10 ? 1 : 0)))) marathons")
    }

    private var citiesCaption: String {
        showsNew ? String(localized: "cities · \(insights.firsts.count) new") : String(localized: "cities")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                if let since {
                    Text(String(localized: "Since \(since.formatted(.dateTime.year().month()))")).font(.footnote).foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text((insights.meters / 1_000).formatted(.number.precision(.fractionLength(0))))
                        .font(.system(.largeTitle, design: .rounded, weight: .semibold)).monospacedDigit()
                    Text("km").font(.system(.title3, design: .rounded, weight: .semibold))
                }
                .foregroundStyle(Color.accentColor)
                Text(earth).font(.footnote).foregroundStyle(.secondary)
            }
            Divider()
            HStack(alignment: .top, spacing: Spacing.m) {
                stat(insights.cities.formatted(), caption: citiesCaption, identifier: "insights-cities", action: insights.cities > 0 ? openCities : nil)
                stat(insights.countries.formatted(), caption: String(localized: "countries & regions"), identifier: "insights-countries",
                     action: insights.countries > 0 ? openCountries : nil)
                stat(insights.days.count.formatted(), caption: String(localized: "days on the map"), identifier: "insights-days", action: nil)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    @ViewBuilder
    private func stat(_ value: String, caption: String, identifier: String, action: (() -> Void)?) -> some View {
        let label = VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                Text(value).font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit().foregroundStyle(.primary)
                if action != nil {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            Text(caption).font(.footnote).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let action {
            Button(action: action) { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityIdentifier(identifier)
        } else {
            label.accessibilityElement(children: .combine)
        }
    }
}
