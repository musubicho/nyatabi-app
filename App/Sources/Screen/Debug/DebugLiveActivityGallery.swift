import LedgerDomain
import SwiftUI

struct DebugLiveActivityGallery: View {
    private static let ledger = EntityID(rawValue: 1)

    private static func stop(_ id: Int64, _ kind: PlanKind, _ title: String, in minutes: Double, lasting: Double? = nil) -> TripActivityAttributes.Stop {
        let start = Date.now.addingTimeInterval(minutes * 60)
        return .init(id: EntityID(rawValue: id), kind: kind, title: title, start: start, end: lasting.map { start.addingTimeInterval($0 * 60) })
    }

    private static let train = stop(2, .train, "Nozomi 23 Kyoto → Tokyo", in: 25, lasting: 135)
    private static let lunch = stop(3, .meal, "Lunch at Tsukiji", in: 180)
    private static let spend = TripActivityAttributes.Spend.shown(Money(minor: 12_480, currency: "JPY"), count: 6)

    private static let cases: [(String, TripActivityDisplay)] = [
        ("Up next", TripActivityDisplay(.init(phase: .upcoming, plan: train, later: lunch, spend: spend, day: 3, dayCount: 5), isStale: false)),
        ("On board, live distance", TripActivityDisplay(.init(
            phase: .onBoard, plan: stop(2, .train, "Nozomi 23", in: -40, lasting: 135), later: lunch,
            progress: .init(startedAt: .now.addingTimeInterval(-40 * 60), arrival: .now.addingTimeInterval(48 * 60), remainingMeters: 182_000),
            spend: spend, day: 3, dayCount: 5), isStale: false)),
        ("Departure time passed", TripActivityDisplay(.init(phase: .missedDeparture, plan: stop(2, .train, "Nozomi 23", in: -12, lasting: 135),
                                                             later: lunch, spend: spend, day: 3, dayCount: 5), isStale: false)),
        ("Departed, no end time", TripActivityDisplay(.init(phase: .departed, plan: stop(4, .bus, "Airport Limousine", in: -18), later: lunch,
                                                             spend: spend, day: 3, dayCount: 5), isStale: false)),
        ("Stale, flipped to the next stop", TripActivityDisplay(.init(phase: .upcoming, plan: train, later: lunch, spend: spend, day: 3, dayCount: 5),
                                                                       isStale: true)),
        ("Stale, nothing after", TripActivityDisplay(.init(phase: .upcoming, plan: lunch, spend: spend, day: 3, dayCount: 5), isStale: true)),
        ("Amounts masked", TripActivityDisplay(.init(phase: .upcoming, plan: train, later: lunch, spend: .masked(currency: "JPY", count: 6),
                                                     day: 3, dayCount: 5), isStale: false)),
        ("Spend hidden", TripActivityDisplay(.init(phase: .upcoming, plan: train, later: lunch, spend: .hidden, day: 3, dayCount: 5), isStale: false)),
        ("Day done", TripActivityDisplay(.init(phase: .dayDone, spend: spend, day: 3, dayCount: 5), isStale: false)),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                ForEach(Self.cases, id: \.0) { title, display in
                    Text(verbatim: title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    TripActivityLockView(display: display, ledgerId: Self.ledger)
                        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    TripActivityHeader(display: display)
                        .padding(.horizontal, 20).padding(.vertical, 16)
                        .background(.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
                        .environment(\.colorScheme, .dark)
                }
            }
            .padding(Spacing.l)
        }
        .background(Color.pageBackground)
        .navigationTitle("Live Activity")
    }
}
