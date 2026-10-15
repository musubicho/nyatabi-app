import SwiftUI
import WidgetKit

struct WatchJourneyEntry: TimelineEntry {
    var date: Date
    var snapshot: WatchJourneySnapshot
    var recording: WatchRecordingState?

    var active: WatchRecordingState? { recording.flatMap { $0.recording.endedAt == nil ? $0 : nil } }
    var journey: WatchJourney? { snapshot.journey(id: active?.recording.journeyID, at: date) }
    var plan: WatchJourneyPlan? { journey?.next(at: date) }
}

struct WatchJourneyProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchJourneyEntry { WatchJourneyEntry(date: .now, snapshot: .empty) }

    func getSnapshot(in context: Context, completion: @escaping (WatchJourneyEntry) -> Void) {
        completion(entry(at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchJourneyEntry>) -> Void) {
        let now = Date()
        let dates = (0..<12).map { now.addingTimeInterval(Double($0) * 5 * 60) }
        completion(Timeline(entries: dates.map { entry(at: $0) }, policy: .after(now.addingTimeInterval(60 * 60))))
    }

    private func entry(at date: Date) -> WatchJourneyEntry {
        WatchJourneyEntry(date: date, snapshot: WatchJourneyCache.read(), recording: WatchJourneyCache.activity())
    }
}

struct WatchJourneyWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: WatchJourneyEntry

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                if let active = entry.active {
                    Text(active.paused ? String(localized: "Recording Paused") : String(localized: "Recording Footprints"))
                } else if let plan = entry.plan {
                    Text("\(plan.localTime ?? "") \(plan.title)")
                } else { Text("Nyatabi") }
            case .accessoryCircular:
                VStack(spacing: 2) {
                    Image(entry.active == nil ? "musubi-calendar" : "musubi-footprint")
                        .resizable().scaledToFit().frame(width: 20, height: 20).widgetAccentable()
                    if let active = entry.active {
                        WatchRecordingTimer(state: active).font(.caption2)
                    } else { Text(entry.plan?.localTime ?? String(localized: "Today")).font(.caption2).monospacedDigit() }
                }
            default:
                VStack(alignment: .leading, spacing: 2) {
                    if let active = entry.active {
                        Text(active.paused ? String(localized: "Recording Paused") : String(localized: "Recording Footprints"))
                            .font(.headline).widgetAccentable()
                        WatchRecordingTimer(state: active)
                    } else if let plan = entry.plan {
                        Text(plan.localTime ?? String(localized: "Up Next")).font(.headline).widgetAccentable()
                        Text(plan.title).lineLimit(1)
                        if let place = plan.destination ?? plan.place { Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    } else {
                        Text(entry.journey?.name ?? "Nyatabi").font(.headline).widgetAccentable()
                        Text("Today's Journey").font(.caption)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .containerBackground(.black, for: .widget)
        .widgetURL(URL(string: entry.active == nil ? "nyatabiwatch://today" : "nyatabiwatch://footprints"))
    }
}

@main struct WatchJourneyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WatchJourneyCache.widgetKind, provider: WatchJourneyProvider()) { entry in
            WatchJourneyWidgetView(entry: entry)
        }
        .configurationDisplayName("Journey & Footprints")
        .description("Your next plan and recording status, on your watch face.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
