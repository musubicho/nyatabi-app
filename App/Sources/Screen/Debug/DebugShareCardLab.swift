import GRDB
import LedgerDomain
import SwiftUI

struct DebugShareCardLab: View {
    let sample: TrailTrip
    var onOpen: (FootprintShareModel.Source) -> Void
    @State private var trips: [Ledger] = []

    var body: some View {
        Form {
            Section {
                row("Kyoto sample", subtitle: "Trip card") { onOpen(.trip(sample)) }
                ForEach(trips, id: \.id) { ledger in
                    row(ledger.name, subtitle: "Trip card · real track") {
                        if let trip = TrailTripLoader.load(ledger) { onOpen(.trip(trip)) }
                    }
                }
            } header: {
                Text(verbatim: "Trips")
            }
            Section {
                row("All Time", subtitle: "Range card") { onOpen(DebugShareCardLink.allTime) }
                row("This year", subtitle: "Range card") { onOpen(DebugShareCardLink.thisYear) }
                #if DEBUG
                row("Seed Kyoto footprint", subtitle: "Appends the sample track for range cards") {
                    try? FootprintRecorder.shared.debugSeed(sample.points)
                }
                #endif
            } header: {
                Text(verbatim: "Insights")
            }
        }
        .settingsStyle()
        .task { trips = Self.tripLedgers() }
    }

    private func row(_ title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            TileRow(title, subtitle: subtitle, symbol: "square.and.arrow.up", color: .kin, chevron: true)
        }
        .tint(.primary)
    }

    private static func tripLedgers() -> [Ledger] {
        let ledgers = (try? AppServices.store.writer.read { try Ledger.filter(Column("deletedAt") == nil).fetchAll($0) }) ?? []
        return ledgers.filter(\.isTrip)
    }
}

struct DebugShareCardLink {
    static let allTime = FootprintShareModel.Source.range(DateInterval(start: .distantPast, end: .distantFuture), title: "Footprint · All Time")
    static var thisYear: FootprintShareModel.Source {
        let year = Calendar.current.dateInterval(of: .year, for: .now) ?? DateInterval(start: .now, duration: 0)
        return .range(year, title: "Footprint · \(Calendar.current.component(.year, from: .now))")
    }

    var source: FootprintShareModel.Source
    var options = FootprintShareOptions()
    var includeEveryday = false
    var seed = false

    init(_ spec: String, sample: TrailTrip) {
        source = .trip(sample)
        for part in spec.split(separator: "+").map(String.init) {
            switch part {
            case "all": source = Self.allTime
            case "year": source = Self.thisYear
            case "seed": seed = true
            case "everyday": includeEveryday = true
            case "post": options.aspect = .post
            default: if let base = FootprintShareBase(rawValue: part) { options.base = base }
            }
        }
    }

    @MainActor
    func model() -> FootprintShareModel {
        #if DEBUG
        if seed { try? FootprintRecorder.shared.debugSeed(KyotoTrailSample.trip.points) }
        #endif
        let model = FootprintShareModel(source: source)
        model.options = options
        model.includeEveryday = includeEveryday
        return model
    }
}
