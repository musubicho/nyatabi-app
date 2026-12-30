import LedgerDomain
import SwiftUI

struct DailyHero {
    struct Bar: Hashable, Identifiable {
        var day: Int
        var minor: Int64
        var startsWeek: Bool
        var isWeekend: Bool
        var isFuture: Bool
        var isToday: Bool
        var name: String
        var id: Int { day }
    }

    struct Peek: Hashable {
        var label: String
        var minors: [Int64]
    }

    var title: String
    var year: String
    var totalTitle: String
    var total: Money
    var rangeTitle = ""
    var rangeTotal = Money(minor: 0, currency: "")
    var allTotal = Money(minor: 0, currency: "")
    var count: Int
    var average: String?
    var bars: [Bar]
    var previous: Peek?
    var next: Peek?
    var selected: Bar?
    var selectedTotal: Money

    var scale: Int64 {
        max(1, (bars.map(\.minor) + (previous?.minors ?? []) + (next?.minors ?? [])).max() ?? 1)
    }
}

struct TripHero {
    var focus: Money
    var count: Int
    var detail: String?
    var shares: [HomeRow.Share]
    var tripShares: [HomeRow.Share] = []
    var next: Plan?
    var later: (plan: Plan, day: String)?
    var prepaid: Money
}

struct ShareStrip: View {
    var shares: [HomeRow.Share]

    var body: some View {
        let total = max(1, shares.reduce(Int64(0)) { $0 + $1.amount.minor })
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                let width = proxy.size.width - CGFloat(max(shares.count - 1, 0)) * 2
                HStack(spacing: 2) {
                    ForEach(shares, id: \.self) { share in
                        color(share).frame(width: max(0, width * CGFloat(share.amount.minor) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
            Text(legend).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shares.map { "\(name($0)) \($0.amount.formatted)" }.joined(separator: ", "))
    }

    private var legend: AttributedString {
        var text = AttributedString()
        for (index, share) in shares.enumerated() {
            var dot = AttributedString("■\u{00A0}")
            dot.foregroundColor = color(share)
            text += dot + AttributedString("\(name(share))\u{00A0}\(share.amount.formatted)" + (index < shares.count - 1 ? "   " : ""))
        }
        return text
    }

    private func color(_ share: HomeRow.Share) -> Color {
        share.isRest ? Color(uiColor: .tertiaryLabel) : Color(uiColor: CategoryStyle.color(for: share.category))
    }

    private func name(_ share: HomeRow.Share) -> String {
        CategoryPresets.displayName(for: share.category) ?? share.category
    }
}
