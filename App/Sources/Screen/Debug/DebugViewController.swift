#if DEBUG
import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct DebugView: View {
    static let spikes: [(id: String, title: String, symbol: String, subtitle: String)] = [
        ("open-sandbox-spike", "JS sandbox engines", "cpu", "JSC vs QuickJS: stopping a runaway script, speed, host calls"),
    ]
    static let spreadScenarios: [(id: String, title: String)] = [
        ("open-spread:expense", "Expense"), ("open-spread:journey", "Journey Map"), ("open-spread:map", "Ledger Map"),
        ("open-spread:group", "Group Chat"), ("open-spread:past", "Past Only"),
        ("open-spread:toast-left", "Toast · Left Touch"), ("open-spread:toast-right", "Toast · Right Touch"),
    ]

    var onOpen: (String) -> Void
    var onReset: () -> Void
    @State private var confirmingReset = false
    @AppStorage(CodeMode.key) private var codeMode = true

    var body: some View {
        Form {
            seed
            fixtures
            sampleDataset
            footprint
            Section("Settings") {
                row("open-agent-settings", "App Settings", "gearshape.2")
                row("open-siri-settings", "Siri", "mic")
                row("open-live-activity-settings", "Live Activities", "platter.filled.top.iphone")
                Toggle(isOn: $codeMode) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "Code mode")
                        Text(verbatim: "On: chats run tools as repl scripts. Off: the classic tools. Takes effect from the next message.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("debug-code-mode")
            }
            .listRowBackground(Color.cardBackground)
            Section {
                ForEach(Self.spikes, id: \.id) { row($0.id, $0.title, $0.symbol, subtitle: $0.subtitle) }
            } header: {
                Text("Spikes")
            } footer: {
                Text("Every spike or experiment gets a row here, never only a -debug-open launch argument.")
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
    }

    private var seed: some View {
        Section {
            Button("Reset Real Database…", role: .destructive) { confirmingReset = true }
                .accessibilityIdentifier("data-reset")
                .confirmationDialog("Erase the real local database and write the fixture ledgers?", isPresented: $confirmingReset, titleVisibility: .visible) {
                    Button("Reset", role: .destructive, action: onReset)
                }
            row("seed-booking-trip:Naha Trip", "Seed Booking Trip", "suitcase", subtitle: "Naha Trip, 1–6 Nov, with a lodging plan")
        } header: {
            Text("Seed Data")
        } footer: {
            Text("DEBUG builds only. Reads and writes the real local database.")
        }
        .listRowBackground(Color.cardBackground)
    }

    private var fixtures: some View {
        Section("Fixture Shortcuts") {
            row("open-ledger", "Ledger", "list.bullet")
            row("open-map", "Map", "map")
            row("open-detail", "Latest Expense Detail", "doc.text.magnifyingglass")
            row("open-detail-receipt", "Latest Expense · Receipt", "doc.richtext", subtitle: "Attaches a QA receipt with the sample dataset on")
            row("open-detail-place", "Expense with a Place", "mappin.and.ellipse")
            row("open-detail-reimbursed", "Expense Partly Reimbursed", "checkmark.seal", subtitle: "Marks half of your share on the latest expense")
            row("open-ledger-settings", "Ledger Settings / FX", "gearshape")
            row("open-chat", "Agent Chat", "sparkles")
            row("open-home-chat", "Home Chat", "house")
            row("open-journey-share", "Journey Share", "square.and.arrow.up")
            menu("Spread Scenarios", "rectangle.split.2x1", detail: "\(Self.spreadScenarios.count) scenarios", items: Self.spreadScenarios, identifier: "debug-spread")
            menu("Sample Receipt Scan", "doc.viewfinder", detail: "First ledger", items: [
                ("scan-receipt:", "Scan and Recognize"),
                ("remote-receipt:", "Remote Copy"),
            ], identifier: "debug-sample-receipt")
        }
        .listRowBackground(Color.cardBackground)
    }

    private var sampleDataset: some View {
        Section {
            row("open-journey-map", "Journey Map", "point.topleft.down.to.point.bottomright.curvepath")
            row("open-journey-map-cache", "Journey Map · Cached Estimates", "clock.arrow.circlepath")
            row("open-daily-map-qa", "Daily Map", "calendar")
            row("open-proposal-map-qa", "Proposal Route Map", "map")
        } header: {
            Text("Sample Dataset QA")
        } footer: {
            Text("Each one creates a QA ledger. Needs Developer › Sample Dataset; does nothing otherwise.")
        }
        .listRowBackground(Color.cardBackground)
    }

    private var footprint: some View {
        Section {
            row("open-footprint-review", "Review", "checklist")
            row("open-add-home", "Add Home", "house.lodge")
            row("open-footprint-settings", "Footprint Settings", "gearshape")
            menu("Insights", "chart.bar", detail: "Open or seed", items: [
                ("open-footprint-insights", "Open"),
                ("open-footprint-insights:seed", "Seed Kyoto, Then Open"),
            ], identifier: "debug-footprint-insights")
            menu("Footprint Map", "map", detail: "Open or seed", items: [
                ("open-footprint-map", "Open"),
                ("open-footprint-map:seed", "Seed Kyoto, Then Open"),
                ("open-footprint-map:custom", "Custom Range"),
            ], identifier: "debug-footprint-map")
            menu("Today Map", "figure.walk", detail: "Seed a walk", items: [
                ("open-today-map", "Timeline"),
                ("open-today-map:detail", "Stay Detail"),
                ("open-today-map:replay", "Replay"),
                ("open-home-footprint:card", "Home Card"),
                ("open-home-footprint:recording", "Home Card, Recording"),
            ], identifier: "debug-today-map")
        } header: {
            Text("Footprint")
        } footer: {
            Text("Seeding appends the Kyoto sample to the real footprint store.")
        }
        .listRowBackground(Color.cardBackground)
    }

    private func row(_ id: String, _ title: String, _ symbol: String, subtitle: String? = nil) -> some View {
        Button { onOpen(id) } label: {
            TileRow(title, subtitle: subtitle, symbol: symbol, color: .kin, chevron: true)
        }
        .tint(.primary)
        .accessibilityIdentifier(id)
    }

    private func menu(_ title: String, _ symbol: String, detail: String, items: [(id: String, title: String)], identifier: String) -> some View {
        Menu {
            ForEach(items, id: \.id) { item in
                Button(item.title) { onOpen(item.id) }
            }
        } label: {
            TileRow(title, symbol: symbol, color: .kin) { Text(verbatim: detail) }
        }
        .tint(.primary)
        .accessibilityIdentifier(identifier)
    }
}

final class DebugViewController: UIHostingController<DebugView> {
    init() {
        super.init(rootView: DebugView(onOpen: { _ in }, onReset: {}))
        title = "Debug Tools"
        navigationItem.largeTitleDisplayMode = .never
        rootView = DebugView { [weak self] in
            self?.open($0)
        } onReset: {
            try? DebugSeed.reset(AppServices.store)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func open(_ id: String) {
        if DeveloperCatalog.open(id, from: self) { return }
        if DebugSpreadScenarios.open(id, from: self) { return }
        if DebugTodayFootprint.open(id, from: self) { return }
        if id.hasPrefix("scan-receipt:") { return scanSampleReceipt(ledgerName: String(id.dropFirst("scan-receipt:".count))) }
        if id.hasPrefix("remote-receipt:") { return scanSampleReceipt(ledgerName: String(id.dropFirst("remote-receipt:".count)), remote: true) }
        if id.hasPrefix("seed-booking-trip:") { return seedBookingTrip(name: String(id.dropFirst("seed-booking-trip:".count))) }
        if id == "open-journey-share", let fixtures = DebugFixtures.load(store: AppServices.store) {
            present(UINavigationController(rootViewController: JourneyShareManageController(ledger: fixtures.ledger, date: nil)), animated: false)
            return
        }
        guard let controller = makeController(id) else { return }
        if id == "open-detail-receipt" {
            present(UINavigationController(rootViewController: controller), animated: false)
            return
        }
        navigationController?.pushViewController(controller, animated: true)
        if let chat = controller as? ChatViewController, ProcessInfo.processInfo.arguments.contains("-debug-stage-photo"),
           let image = sampleReceipt().flatMap(UIImage.init(data:)) {
            chat.composer.addAttachment(image, capturedAt: .now)
        }
        if let chat = controller as? ChatViewController, ProcessInfo.processInfo.arguments.contains("-debug-photo-panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak chat] in
                guard let composer = chat?.composer else { return }
                ComposerPhotoPicker.presentPanel(for: composer)
            }
        }
    }

    private func ledger(named name: String) -> Ledger? {
        let store = AppServices.store
        let found = try? store.writer.read { try Ledger.filter(Column("name") == name && Column("deletedAt") == nil).fetchOne($0) }
        guard found == nil, ProcessInfo.processInfo.arguments.contains("-debug-create-ledger") else { return found }
        return try? store.createLedger(name: name, currency: "CNY", myName: "我").ledger
    }

    private func sampleReceipt() -> Data? {
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appending(path: "e2e-receipt.jpg")
        let fallback = ProcessInfo.processInfo.environment["E2E_RECEIPT_FILE"].map { URL(filePath: $0) }
        return (try? Data(contentsOf: file)) ?? fallback.flatMap { try? Data(contentsOf: $0) }
    }

    private func scanSampleReceipt(ledgerName: String, remote: Bool = false) {
        let store = AppServices.store
        guard let data = sampleReceipt() else {
            let alert = UIAlertController(title: "No sample receipt", message: "Put e2e-receipt.jpg in Documents, or set E2E_RECEIPT_FILE.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return
        }
        guard let ledger = ledgerName.isEmpty ? DebugFixtures.load(store: store)?.ledger : ledger(named: ledgerName),
              let receipt = try? store.saveReceipt(ledgerId: ledger.id, original: data,
                                                   image: UIImage(data: data).flatMap(LedgerViewController.receiptJPEG) ?? data) else { return }
        let activity = LedgerViewController(ledger: ledger)
        navigationController?.pushViewController(activity, animated: false)
        activity.loadViewIfNeeded()
        if remote { try? store.forgetReceiptFiles(id: receipt.id) }
        activity.openReceipt(receipt.id, recognize: !remote)
    }

    private func seedBookingTrip(name: String) {
        let store = AppServices.store
        guard let (ledger, _) = try? store.createLedger(name: name, currency: "CNY", startsOn: "2026-11-01", endsOn: "2026-11-06", members: ["小周"], myName: "小明"),
              (try? store.setLedgerTimeZone(id: ledger.id, timeZone: "Asia/Tokyo")) != nil,
              (try? store.createPlan(PlanDraft(ledgerId: ledger.id, kind: .lodging, title: "那霸住宿", startDate: "2026-11-01", endDate: "2026-11-04"))) != nil
        else { return }
        navigationController?.pushViewController(LedgerViewController(ledger: ledger), animated: false)
    }

    private static func seedKyoto(yearsBack: Int = 0) {
        let points = KyotoTrailSample.trip.points
        guard let last = points.last?.at, let end = Calendar.current.date(byAdding: .year, value: -yearsBack, to: .now) else { return }
        let shift = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: last), to: Calendar.current.startOfDay(for: end)).day ?? 0
        try? FootprintRecorder.shared.debugSeed(points.map {
            TrackPoint(at: $0.at.addingTimeInterval(Double(shift) * 86_400), latitude: $0.latitude, longitude: $0.longitude, accuracy: $0.accuracy, source: $0.source)
        })
    }

    private static func footprintInsights(_ options: [String]) -> UIViewController {
        if options.contains("seed") {
            seedKyoto(yearsBack: 1)
            seedKyoto()
        }
        let insights = FootprintInsightsViewController()
        if let range = options.first(where: { $0.hasPrefix("range=") }).flatMap({ Int($0.dropFirst("range=".count)) }) {
            insights.range = range
        }
        return insights
    }

    private static func footprintMap(_ options: [String]) -> UIViewController {
        if options.contains("seed") { seedKyoto() }
        if let style = options.first(where: { $0.hasPrefix("style=") }).flatMap({ FootprintMapStyle(rawValue: String($0.dropFirst("style=".count))) }) {
            FootprintMapStyle.stored = style
        }
        if let day = options.first(where: { $0 == "day" || $0.hasPrefix("day=") }) {
            return FootprintBrowserViewController.day(day == "day" ? LocalClock.string(.now, in: .current) : String(day.dropFirst("day=".count)))
        }
        let key = options.first { $0.hasPrefix("range=") }.map { String($0.dropFirst("range=".count)) }
        let map = FootprintBrowserViewController(range: FootprintRange.presets.first { $0.key == key } ?? .all)
        if options.contains("custom") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { map.presentCustomRange() } }
        return map
    }

    private func makeController(_ id: String) -> UIViewController? {
        let store = AppServices.store
        switch id {
        case "open-footprint-review": return FootprintReviewViewController()
        case "open-add-home": return AddHomeViewController()
        case "open-footprint-settings": return FootprintSettingsViewController()
        case "open-siri-settings": return SiriSettingsViewController()
        case "open-live-activity-settings": return LiveActivitySettingsViewController()
        case "open-sandbox-spike": return UIHostingController(rootView: SandboxSpikeView())
        case let route where route == "open-footprint-insights" || route.hasPrefix("open-footprint-insights:"):
            return Self.footprintInsights(route.split(separator: ":").dropFirst().map(String.init))
        case let route where route == "open-footprint-map" || route.hasPrefix("open-footprint-map:"):
            return Self.footprintMap(route.split(separator: ":").dropFirst().map(String.init))
        case let route where route.hasPrefix("import-footprint:"):
            let file = String(route.dropFirst("import-footprint:".count))
            FootprintImporter.shared.start(AppServices.dataRoot.appending(path: file))
            let settings = FootprintSettingsViewController()
            settings.showsImport = true
            return settings
        default: break
        }
        if id == "open-home-chat" { return try? ChatViewController(scope: .home) }
        if id.hasPrefix("open-ledger-chat:") {
            let name = String(id.dropFirst("open-ledger-chat:".count))
            guard let ledger = ledger(named: name) else { return nil }
            return try? ChatViewController(ledger: ledger)
        }
        if id.hasPrefix("open-ledger-settings:") {
            let name = String(id.dropFirst("open-ledger-settings:".count))
            guard let ledger = try? store.writer.read({ try Ledger.filter(Column("name") == name && Column("deletedAt") == nil).fetchOne($0) }) else { return nil }
            return LedgerSettingsViewController(ledgerId: ledger.id)
        }
        if id.hasPrefix("open-ledger-settings-group:") {
            let name = String(id.dropFirst("open-ledger-settings-group:".count))
            guard let ledger = try? store.writer.read({ try Ledger.filter(Column("name") == name && Column("deletedAt") == nil).fetchOne($0) }) else { return nil }
            let ledgerId = ledger.id
            let me = AppServices.actorId
            try? store.markShared(ledgerId: ledgerId)
            try? store.markGroupShared(ledgerId: ledgerId)
            if let companion = try? store.addParticipant(ledgerId: ledgerId, name: "Mika") {
                try? store.writer.write { db in
                    try Member(id: EntityID(), ledgerId: ledgerId, participantId: companion.id, actorId: EntityID(), role: .editor,
                               createdAt: Date(), updatedAt: Date(), version: 1, createdBy: me, updatedBy: me).insert(db)
                }
            }
            return LedgerSettingsViewController(ledgerId: ledgerId)
        }
        if id.hasPrefix("open-ledger:") {
            let name = String(id.dropFirst("open-ledger:".count))
            guard let ledger = try? store.writer.read({ try Ledger.filter(Column("name") == name && Column("deletedAt") == nil).fetchOne($0) }) else { return nil }
            return LedgerViewController(ledger: ledger)
        }
        guard let fixtures = DebugFixtures.load(store: store) else { return nil }
        switch id {
        case "open-ledger":
            return LedgerViewController(ledger: fixtures.ledger)
        case "open-map":
            return LedgerMapViewController(ledgerId: fixtures.ledger.id)
        case "open-detail", "open-detail-receipt":
            guard let latest = try? store.writer.read({ try LedgerStore.fetchLedgerRows($0, ledgerId: fixtures.ledger.id).first }) else { return nil }
            if id == "open-detail-receipt", DeveloperMode.isSandbox {
                let data = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 600)).jpegData(withCompressionQuality: 0.8) { context in
                    UIColor.white.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 300, height: 600))
                    ("Receipt QA" as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.foregroundColor: UIColor.black])
                }
                guard var receipt = try? store.saveReceipt(ledgerId: fixtures.ledger.id, original: data, image: data) else { return nil }
                receipt.expenseId = latest.id
                try? store.writer.write { try receipt.update($0) }
            }
            return ExpenseDetailViewController(expenseId: latest.id, myParticipantId: fixtures.me)
        case "open-detail-place":
            guard let row = try? store.writer.read({ try LedgerStore.fetchLedgerRows($0, ledgerId: fixtures.ledger.id).first { $0.placeId != nil } }) else { return nil }
            return ExpenseDetailViewController(expenseId: row.id, myParticipantId: fixtures.me)
        case "open-ledger-settings":
            return LedgerSettingsViewController(ledgerId: fixtures.ledger.id)
        case "open-chat":
            return try? ChatViewController(ledger: fixtures.ledger)
        case "open-agent-settings":
            return AgentSettingsViewController()
        case "open-local-ai":
            return LocalAISettingsViewController()
        case "open-sync":
            return DeveloperDataViewController()
        default:
            return nil
        }
    }
}
#endif
