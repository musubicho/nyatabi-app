import LedgerDomain
import SwiftUI

struct InsightsCalendar: View {
    var year: Int
    var days: [String: FootprintInsights.DayKind]
    var open: (String) -> Void
    @State private var size = CGSize.zero

    private static let label: CGFloat = 18
    private static let gap: CGFloat = 2

    private var side: CGFloat { min((size.width - Self.label) / 31 - Self.gap, size.height / 12 - Self.gap) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Canvas { context, size in
                let side = min((size.width - Self.label) / 31 - Self.gap, (size.height / 12) - Self.gap)
                let today = LocalClock.string(.now, in: .current)
                for month in 0..<12 {
                    let y = CGFloat(month) * (side + Self.gap)
                    context.draw(Text(verbatim: String(month + 1)).font(.system(size: 9)).monospacedDigit().foregroundStyle(.secondary),
                                 at: CGPoint(x: 7, y: y + side / 2))
                    for day in 1...Self.length(year, month + 1) {
                        let key = Self.key(year, month + 1, day)
                        let rect = CGRect(x: Self.label + CGFloat(day - 1) * (side + Self.gap), y: y, width: side, height: side)
                        let path = Path(roundedRect: rect, cornerRadius: 2)
                        switch days[key] {
                        case .trip: context.fill(path, with: .color(.accentColor))
                        case .everyday: context.fill(path, with: .color(Color.kin.opacity(0.45)))
                        case .uncertain: context.stroke(path, with: .color(.secondary), lineWidth: 1)
                        case nil: context.fill(path, with: .color(.primary.opacity(key > today ? 0.025 : 0.07)))
                        }
                    }
                }
            }
            .frame(height: 12 * 11)
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .gesture(SpatialTapGesture().onEnded { tap(at: $0.location) })
            .accessibilityLabel(Text("\(days.count) days on the map in \(String(year))"))
            HStack(spacing: Spacing.l) {
                if count(.trip) > 0 { legend(.accentColor, count(.trip), String(localized: "Trip")) }
                if count(.everyday) > 0 { legend(Color.kin.opacity(0.45), count(.everyday), String(localized: "Everyday")) }
                if count(.uncertain) > 0 { legend(.secondary, count(.uncertain), String(localized: "Not Yet Determined")) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, Spacing.s)
    }

    private func count(_ kind: FootprintInsights.DayKind) -> Int { days.values.filter { $0 == kind }.count }

    private func tap(at point: CGPoint) {
        guard side > 0 else { return }
        let month = Int(point.y / (side + Self.gap)) + 1
        let day = Int((point.x - Self.label) / (side + Self.gap)) + 1
        guard point.x >= Self.label, (1...12).contains(month), (1...Self.length(year, month)).contains(day) else { return }
        let key = Self.key(year, month, day)
        if days[key] != nil { open(key) }
    }

    private func legend(_ color: Color, _ count: Int, _ title: String) -> some View {
        HStack(spacing: Spacing.xs) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(title)
            Text(count.formatted()).monospacedDigit()
        }
    }

    private static func key(_ year: Int, _ month: Int, _ day: Int) -> String { String(format: "%04d-%02d-%02d", year, month, day) }

    private static func length(_ year: Int, _ month: Int) -> Int {
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: year, month: month)) else { return 31 }
        return calendar.range(of: .day, in: .month, for: date)?.count ?? 31
    }
}

struct InsightsYearRow: View {
    var counts: InsightsYear

    private var length: Double {
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: counts.year)) else { return 365 }
        return Double(calendar.range(of: .day, in: .year, for: date)?.count ?? 365)
    }

    private var detail: String {
        String(AttributedString(localized: "^[\(counts.total) day](inflect: true) · \(counts.trip) on trips").characters)
    }

    var body: some View {
        HStack(spacing: Spacing.m) {
            Text(verbatim: String(counts.year)).font(.body.weight(.semibold)).monospacedDigit()
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Canvas { context, size in
                    var x: CGFloat = 0
                    for (value, color) in [(counts.trip, Color.accentColor), (counts.everyday, Color.kin.opacity(0.45)), (counts.uncertain, Color.secondary.opacity(0.5))] {
                        let width = size.width * CGFloat(Double(value) / length)
                        context.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(color))
                        x += width
                    }
                }
                .frame(height: 10)
                .background(Color.primary.opacity(0.07))
                .clipShape(Capsule())
                .accessibilityHidden(true)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct InsightsSceneBar: View {
    var shares: [InsightsShare]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Canvas { context, size in
                let width = size.width - CGFloat(max(0, shares.count - 1)) * 2
                var x: CGFloat = 0
                for share in shares {
                    let span = max(2, width * share.fraction)
                    context.fill(Path(CGRect(x: x, y: 0, width: span, height: size.height)), with: .color(share.scene.barColor))
                    x += span + 2
                }
            }
            .frame(height: 14)
            .clipShape(Capsule())
            .accessibilityHidden(true)
            ForEach(shares, id: \.scene) { share in
                HStack(spacing: Spacing.s) {
                    Circle().fill(share.scene.barColor).frame(width: 8, height: 8)
                    Text(share.scene.title)
                    Spacer(minLength: Spacing.s)
                    Text(Self.detail(fraction: share.fraction, seconds: share.seconds)).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            Text("Only supported stops are counted. Movement and gaps are excluded.").font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, Spacing.s)
    }

    static func detail(fraction: Double, seconds: TimeInterval) -> String {
        let hours = Duration.seconds((seconds / 3_600).rounded() * 3_600).formatted(.units(allowed: [.hours], width: .abbreviated))
        return fraction.formatted(.percent.precision(.fractionLength(0))) + " · " + hours
    }
}

extension FootprintScene {
    var barColor: Color {
        switch self {
        case .everyday: Color.kin.opacity(0.75)
        case .trip: .accentColor
        case .uncertain: Color.secondary.opacity(0.5)
        }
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
