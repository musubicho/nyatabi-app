import LedgerDomain
import SwiftUI

struct InsightsStatGrid: View {
    var insights: FootprintInsights

    private var earth: String {
        let laps = insights.meters / 40_075_000
        if laps >= 1 { return String(localized: "≈ \(laps.formatted(.number.precision(.fractionLength(1))))× around the Earth") }
        if laps >= 0.01 { return String(localized: "≈ \(laps.formatted(.percent.precision(.fractionLength(0)))) of the way around the Earth") }
        let marathons = insights.meters / 42_195
        return String(localized: "≈ \(marathons.formatted(.number.precision(.fractionLength(marathons < 10 ? 1 : 0)))) marathons")
    }

    var body: some View {
        Grid(horizontalSpacing: Spacing.s, verticalSpacing: Spacing.s) {
            GridRow {
                tile((insights.meters / 1_000).formatted(.number.precision(.fractionLength(0))), unit: String(localized: "km"), caption: earth, accent: true)
                tile(insights.cities.formatted(), caption: String(localized: "cities · \(insights.firsts.count) new"))
            }
            GridRow {
                tile(insights.countries.formatted(), caption: String(localized: "countries & regions"))
                tile(insights.days.count.formatted(), caption: String(localized: "days on the map"))
            }
        }
    }

    private func tile(_ value: String, unit: String? = nil, caption: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit()
                if let unit { Text(unit).font(.system(.callout, design: .rounded, weight: .semibold)) }
            }
            .foregroundStyle(accent ? Color.accentColor : .primary)
            Text(caption).font(.footnote).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }
}

struct InsightsCalendar: View {
    var year: Int
    var days: [String: FootprintInsights.DayKind]

    private static let months = Calendar.current.veryShortStandaloneMonthSymbols

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(verbatim: String(year)).font(.headline)
            Canvas { context, size in
                let label: CGFloat = 16, gap: CGFloat = 2
                let side = min((size.width - label) / 31 - gap, (size.height / 12) - gap)
                let today = LocalClock.string(.now, in: .current)
                for month in 0..<12 {
                    let y = CGFloat(month) * (side + gap)
                    context.draw(Text(Self.months[month]).font(.system(size: 9)).foregroundStyle(.secondary), at: CGPoint(x: 5, y: y + side / 2))
                    for day in 1...Self.length(year, month + 1) {
                        let key = String(format: "%04d-%02d-%02d", year, month + 1, day)
                        let rect = CGRect(x: label + CGFloat(day - 1) * (side + gap), y: y, width: side, height: side)
                        let path = Path(roundedRect: rect, cornerRadius: 2)
                        switch days[key] {
                        case .trip: context.fill(path, with: .color(.accentColor))
                        case .everyday: context.fill(path, with: .color(Color.kin.opacity(0.45)))
                        case .unclassified: context.fill(path, with: .color(.secondary.opacity(0.45)))
                        case nil: context.fill(path, with: .color(.primary.opacity(key > today ? 0.025 : 0.07)))
                        }
                    }
                }
            }
            .frame(height: 12 * 11)
            .accessibilityLabel(Text("\(days.count) days on the map in \(String(year))"))
            HStack(spacing: Spacing.l) {
                legend(.accentColor, String(localized: "Trip"))
                legend(Color.kin.opacity(0.45), String(localized: "Everyday"))
                legend(.secondary.opacity(0.45), String(localized: "Imported"))
                legend(.primary.opacity(0.07), String(localized: "Not recorded"))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, Spacing.s)
    }

    private func legend(_ color: Color, _ title: String) -> some View {
        HStack(spacing: Spacing.xs) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(title)
        }
    }

    private static func length(_ year: Int, _ month: Int) -> Int {
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: year, month: month)) else { return 31 }
        return calendar.range(of: .day, in: .month, for: date)?.count ?? 31
    }
}

struct InsightsTimeBar: View {
    var time: [FootprintInsights.Bucket: TimeInterval]

    private var total: TimeInterval { max(1, time.values.reduce(0, +)) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Canvas { context, size in
                let shown = FootprintInsights.Bucket.allCases.filter { (time[$0] ?? 0) > 0 }
                let width = size.width - CGFloat(max(0, shown.count - 1)) * 2
                var x: CGFloat = 0
                for bucket in shown {
                    let span = max(2, width * (time[bucket] ?? 0) / total)
                    context.fill(Path(CGRect(x: x, y: 0, width: span, height: size.height)), with: .color(bucket.color))
                    x += span + 2
                }
            }
            .frame(height: 14)
            .clipShape(Capsule())
            .accessibilityHidden(true)
            Grid(alignment: .leading, horizontalSpacing: Spacing.l, verticalSpacing: Spacing.s) {
                GridRow { label(.home); label(.work) }
                GridRow { label(.trips); label(.elsewhere) }
            }
        }
        .padding(.vertical, Spacing.s)
    }

    private func label(_ bucket: FootprintInsights.Bucket) -> some View {
        HStack(spacing: Spacing.xs) {
            Circle().fill(bucket.color).frame(width: 8, height: 8)
            Text(bucket.title)
            Text(((time[bucket] ?? 0) / total).formatted(.percent.precision(.fractionLength(0)))).foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.subheadline)
    }
}

extension FootprintInsights.Bucket {
    var title: String {
        switch self {
        case .home: String(localized: "place.kind.home", defaultValue: "Home")
        case .work: String(localized: "Work")
        case .trips: String(localized: "Trips")
        case .elsewhere: String(localized: "Elsewhere")
        }
    }

    var color: Color {
        switch self {
        case .home: .kin
        case .work: Color.kin.opacity(0.35)
        case .trips: .accentColor
        case .elsewhere: .matcha
        }
    }
}
