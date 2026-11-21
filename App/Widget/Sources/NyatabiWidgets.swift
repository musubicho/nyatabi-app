import AppIntents
import LedgerDomain
import SwiftUI
import WidgetKit

@main
struct NyatabiWidgetBundle: WidgetBundle {
    var body: some Widget {
        GlanceWidget()
        DashboardWidget()
        ShortcutWidget()
        ScanControl()
        ExpenseControl()
        ChatControl()
        OutingControl()
        TripLiveActivity()
        OutingLiveActivity()
    }
}

struct FaceEntry: TimelineEntry {
    var date: Date
    var face: WidgetFace
    var shortcuts: [WidgetShortcut] = []
}

private func entries(_ config: WidgetResolver.Config, family: WidgetFamily, preview: Bool) -> [FaceEntry] {
    let snapshot = WidgetStore.read()
    let lock = family == .accessoryRectangular || family == .accessoryInline
    let shows = lock ? WidgetStore.showsLockAmounts : WidgetStore.showsHomeAmounts
    let pick = WidgetStore.autoPick
    let now = Date()
    if preview, snapshot.ledgers.isEmpty { return [FaceEntry(date: now, face: WidgetSamples.trip(showsAmounts: shows))] }
    let ledger = WidgetResolver.resolve(snapshot, pinned: config.ledger, autoPick: pick, date: now)?.0.id
    return WidgetResolver.entryDates(snapshot, ledger: ledger, from: now).map { date in
        FaceEntry(date: date, face: WidgetResolver.face(snapshot, config: config, autoPick: pick, date: date, showsAmounts: shows))
    }
}

struct GlanceProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FaceEntry { FaceEntry(date: Date(), face: WidgetSamples.trip(showsAmounts: true)) }

    func snapshot(for configuration: GlanceConfiguration, in context: Context) async -> FaceEntry {
        entries(configuration.config, family: context.family, preview: context.isPreview)[0]
    }

    func timeline(for configuration: GlanceConfiguration, in context: Context) async -> Timeline<FaceEntry> {
        Timeline(entries: entries(configuration.config, family: context.family, preview: false), policy: .atEnd)
    }
}

struct DashboardProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> FaceEntry {
        FaceEntry(date: Date(), face: WidgetSamples.trip(showsAmounts: true), shortcuts: [.expense, .scan, .chat])
    }

    func snapshot(for configuration: DashboardConfiguration, in context: Context) async -> FaceEntry {
        var entry = entries(configuration.config, family: context.family, preview: context.isPreview)[0]
        entry.shortcuts = shortcuts(configuration)
        return entry
    }

    func timeline(for configuration: DashboardConfiguration, in context: Context) async -> Timeline<FaceEntry> {
        let buttons = shortcuts(configuration)
        let list = entries(configuration.config, family: context.family, preview: false).map { entry in
            var entry = entry
            entry.shortcuts = buttons
            return entry
        }
        return Timeline(entries: list, policy: .atEnd)
    }

    private func shortcuts(_ configuration: DashboardConfiguration) -> [WidgetShortcut] {
        [configuration.first, configuration.second, configuration.third]
    }
}

struct ShortcutEntry: TimelineEntry {
    var date: Date
    var shortcut: WidgetShortcut
}

struct ShortcutProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ShortcutEntry { ShortcutEntry(date: Date(), shortcut: .scan) }

    func snapshot(for configuration: ShortcutConfiguration, in context: Context) async -> ShortcutEntry {
        ShortcutEntry(date: Date(), shortcut: configuration.shortcut)
    }

    func timeline(for configuration: ShortcutConfiguration, in context: Context) async -> Timeline<ShortcutEntry> {
        Timeline(entries: [ShortcutEntry(date: Date(), shortcut: configuration.shortcut)], policy: .never)
    }
}

struct GlanceWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "dev.innei.musubicho.widget.glance", intent: GlanceConfiguration.self, provider: GlanceProvider()) { entry in
            GlanceEntryView(entry: entry)
                .dynamicTypeSize(...AppTypography.maximumSize)
        }
        .configurationDisplayName("Trip Glance")
        .description("Today's spending or your next stop, following the first card on Home.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline])
    }
}

struct GlanceEntryView: View {
    var entry: FaceEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryRectangular:
            WidgetRectangularView(face: entry.face)
                .widgetURL(entry.face.link.url)
                .containerBackground(for: .widget) {}
        case .accessoryInline:
            WidgetInlineView(face: entry.face)
                .widgetURL(entry.face.link.url)
                .containerBackground(for: .widget) {}
        default:
            WidgetSmallView(face: entry.face)
                .widgetURL(entry.face.link.url)
                .containerBackground(for: .widget) { WidgetBackdrop(mascot: entry.face.state == .locked ? .lock : .peek) }
        }
    }
}

struct DashboardWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "dev.innei.musubicho.widget.dashboard", intent: DashboardConfiguration.self, provider: DashboardProvider()) { entry in
            WidgetMediumView(face: entry.face, shortcuts: entry.shortcuts)
                .dynamicTypeSize(...AppTypography.maximumSize)
                .widgetURL(entry.face.link.url)
                .containerBackground(for: .widget) { WidgetBackdrop(mascot: entry.face.state == .locked ? .lock : .peek) }
        }
        .configurationDisplayName("Trip Dashboard")
        .description("A glance at your trip with three quick actions.")
        .supportedFamilies([.systemMedium])
    }
}

struct ShortcutWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "dev.innei.musubicho.widget.shortcut", intent: ShortcutConfiguration.self, provider: ShortcutProvider()) { entry in
            WidgetCircularView(shortcut: entry.shortcut)
                .dynamicTypeSize(...AppTypography.maximumSize)
                .widgetURL(entry.shortcut.link(ledgerId: nil).url)
                .containerBackground(for: .widget) {}
        }
        .configurationDisplayName("Quick Action")
        .description("Scan a receipt, add an expense, or ask Musubi from the Lock Screen.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct ScanControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dev.innei.musubicho.widget.control.scan") {
            ControlWidgetButton(action: OpenShortcutIntent(.scan)) { Label("Scan Receipt", systemImage: WidgetShortcut.scan.symbol) }
        }
        .displayName("Scan Receipt")
        .description("Open the camera to scan a receipt into the current ledger.")
    }
}

struct ExpenseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dev.innei.musubicho.widget.control.expense") {
            ControlWidgetButton(action: OpenShortcutIntent(.expense)) { Label("Add Expense", systemImage: WidgetShortcut.expense.symbol) }
        }
        .displayName("Add Expense")
        .description("Open a new expense in the current ledger.")
    }
}

struct ChatControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dev.innei.musubicho.widget.control.chat") {
            ControlWidgetButton(action: OpenShortcutIntent(.chat)) { Label("Ask Musubi", systemImage: WidgetShortcut.chat.symbol) }
        }
        .displayName("Ask Musubi")
        .description("Open a chat with Musubi in the current ledger.")
    }
}
