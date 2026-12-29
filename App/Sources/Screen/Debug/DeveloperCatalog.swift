import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

@MainActor
enum DeveloperCatalog {
    static let scrollScenarios = ["short-reply", "long-reply", "long-reply-usage", "streaming-reply", "card", "scrolled-card", "long-card", "dismiss-card", "memory-card", "attached-apple-card", "attached-google-card", "photo-bubble", "photo-uploading", "photo-failed", "feedback-card"]

    // Release builds have no seed ledger, and the catalog must never read or write the user's database.
    static let sampleStore: LedgerStore = {
        let store = try! LedgerStore.inMemory()
        try? DebugSeed.seedIfEmpty(store)
        return store
    }()

    static let captureScenes: [(id: String, title: String, mode: CaptureCameraViewController.Mode, state: CameraFeed.State)] = [
        ("open-capture:receipt", "Receipt · Ready", .receipt, .ready(hasFlash: true)),
        ("open-capture:photo", "Photo · Ready", .photo, .ready(hasFlash: true)),
        ("open-capture:denied", "Camera Access Denied", .receipt, .denied),
        ("open-capture:unavailable", "No Camera", .receipt, .unavailable),
    ]

    private static func openDelegated(_ id: String, from controller: UIViewController) -> Bool {
        if GroupChatAcceptance.open(id, from: controller) { return true }
        if DebugGroupPollGalleryController.open(id, from: controller) { return true }
        #if DEBUG
        if DebugBackupScreens.open(id, from: controller) { return true }
        #endif
        return false
    }

    static func open(_ id: String, from controller: UIViewController) -> Bool {
        if openDelegated(id, from: controller) { return true }
        if id == "open-ui-catalog" {
            controller.navigationController?.pushViewController(DeveloperCatalogViewController(), animated: true)
            return true
        }
        if id == "open-scan-receipt" || id == "open-expense-detail" {
            do {
                let sample = try DebugReceiptScreens(store: LedgerStore.inMemory())
                if id == "open-expense-detail" {
                    controller.present(sample.expenseController(), animated: true)
                } else {
                    controller.navigationController?.pushViewController(sample, animated: true)
                }
            } catch {
                let alert = UIAlertController(title: "Couldn't load sample", message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                controller.present(alert, animated: true)
            }
            return true
        }
        if id.hasPrefix("open-form-scan:") {
            let store = AppServices.store
            guard let ledger = try? store.writer.read({ try Ledger.filter(Column("deletedAt") == nil).fetchOne($0) }),
                  let payer = try? store.participants(ledgerId: ledger.id).first?.name else { return true }
            let page = UIGraphicsImageRenderer(size: CGSize(width: 360, height: 480)).jpegData(withCompressionQuality: 0.9) { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 360, height: 480))
                ("SAMPLE CAFE\n\nCoffee       450\nSandwich     650\n\nTOTAL      1,100" as NSString).draw(in: CGRect(x: 28, y: 40, width: 304, height: 400), withAttributes: [
                    .font: UIFont.monospacedSystemFont(ofSize: 20, weight: .regular), .foregroundColor: UIColor.black,
                ])
            }
            let failing = id.hasSuffix("failed")
            let card = ["merchant": "Sample Cafe", "amount": "1100", "currency": ledger.defaultCurrency, "payer": payer, "category": "food", "payment_method": "card",
                        "items": [["name": "Coffee", "amount": "450"], ["name": "Sandwich", "amount": "650"]]] as [String: Any]
            ExpenseForm.present(from: controller, ledger: ledger, sampleScan: ([ReceiptPage(original: page, image: page)], { _, _, _ in
                try await Task.sleep(for: .seconds(1.5))
                let payload = try JSONSerialization.data(withJSONObject: card)
                return ReceiptReadingResult(payload: failing ? nil : String(decoding: payload, as: UTF8.self), reply: failing ? "The total can't be read from this photo." : "")
            }))
            return true
        }
        if let scene = captureScenes.first(where: { $0.id == id }) {
            let sample = CaptureCameraViewController.Sample(state: scene.state) {
                let image = UIGraphicsImageRenderer(size: CGSize(width: 360, height: 640)).image { context in
                    UIColor.white.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 360, height: 640))
                }
                return CapturedPhoto(image: image, original: nil, capturedAt: .now)
            }
            controller.present(CaptureCameraViewController(mode: scene.mode, limit: ReceiptPage.limit, sample: sample) { shots in
                Toast.show("\(shots.count) captured")
            }, animated: true)
            return true
        }
        if id.hasPrefix("open-media:") {
            DebugMediaViewer.open(String(id.dropFirst("open-media:".count)), from: controller)
            return true
        }
        if id.hasPrefix("open-trip-view:") {
            openTrip(stage: String(id.dropFirst("open-trip-view:".count)), from: controller)
            return true
        }
        if id == "open-login" || id.hasPrefix("open-login:") {
            UserDefaults.standard.set(id.split(separator: ":").dropFirst().first.map(String.init), forKey: DeveloperMode.loginBackdropKey)
            controller.presentSignIn(style: .full)
            return true
        }
        if id == "open-onboarding" || id.hasPrefix("open-onboarding:") {
            let options = id.split(separator: ":").dropFirst()
            let startPage = options.first.flatMap { Int($0) } ?? 0
            let onboarding = OnboardingViewController(name: "", avatar: nil, startPage: startPage, focusesName: options.contains("keyboard"), onChoose: { _, _, _ in }, onFinished: {
                controller.presentedViewController?.dismiss(animated: false)
            })
            onboarding.modalPresentationStyle = .fullScreen
            controller.present(onboarding, animated: true)
            return true
        }
        if let paywall = PaywallCatalog.controller(id) {
            controller.present(paywall, animated: true)
            return true
        }
        if id == "open-restoring" {
            let fold = DisplayFold()
            let restoring = FoldHostingController(fold: fold, rootView: DebugRestoringPreview(fold: fold))
            restoring.modalPresentationStyle = .fullScreen
            controller.present(restoring, animated: true)
            return true
        }
        guard let pushed = pushed(id) else { return false }
        controller.navigationController?.pushViewController(pushed, animated: true)
        return true
    }

    private static func openTrip(stage: String, from controller: UIViewController) {
        let now = Date()
        let ledgers = (try? AppServices.store.writer.read { try Ledger.filter(Column("deletedAt") == nil).fetchAll($0) }) ?? []
        let match = ledgers.first { ledger in
            switch TripStage(ledger: ledger, now: now) {
            case .upcoming: stage == "upcoming"
            case .inProgress: stage == "inProgress"
            case .finished: stage == "finished"
            case nil: false
            }
        }
        guard let match else {
            let alert = UIAlertController(title: "No \(stage) trip", message: "Open the sample dataset, or add a trip with these dates.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            controller.present(alert, animated: true)
            return
        }
        controller.navigationController?.pushViewController(LedgerViewController(ledger: match), animated: true)
    }

    private static func nearbyPushed(_ id: String) -> UIViewController? {
        switch id {
        case "open-usage-overview": return UIHostingController(rootView: DebugUsageOverview())
        case "open-widget-gallery": return UIHostingController(rootView: DebugWidgetGallery())
        case "open-live-activity-gallery": return UIHostingController(rootView: DebugLiveActivityGallery())
        case "open-card-drafts:nearby":
            let chat = try? DebugCardDraftChat.make()
            chat?.insertNearbyCards()
            return chat
        default: return nil
        }
    }

    private static func pushed(_ id: String) -> UIViewController? {
        if id == "open-droplet-menu" { return DebugDropletTuner() }
        if id == "open-trail-lab" || id.hasPrefix("open-trail-lab:") {
            let lab = DebugTrailLabController()
            if let screen = id.split(separator: ":").dropFirst().first { DispatchQueue.main.async { lab.open(String(screen)) } }
            return lab
        }
        if id == "open-card-drafts" { return try? DebugCardDraftChat.make() }
        if id == "open-weather-cards" { return try? DebugWeatherCards.make() }
        if let cards = cardsPushed(id) { return cards }
        if let detail = DebugExpenseChangesCards.detail(id) { return detail }
        if id.hasPrefix("open-expense-changes:") { return try? DebugExpenseChangesCards.make(String(id.dropFirst("open-expense-changes:".count))) }
        if let nearby = nearbyPushed(id) { return nearby }
        if id == "open-journey-map" { return try? DebugJourneyMap.make() }
        if id == "open-journey-map-cache" { return try? DebugJourneyMap.make(cachedEstimates: true) }
        if id == "open-daily-map-qa" { return try? DebugJourneyMap.makeDailyMap() }
        if id == "open-proposal-map-qa" { return try? DebugJourneyMap.makeProposalMap() }
        if id.hasPrefix("open-chat-scroll:") {
            return try? DebugChatScrollRegression(scenario: String(id.dropFirst("open-chat-scroll:".count)))
        }
        if id == "open-chat-regression" {
            return DebugFixtures.load(store: sampleStore).flatMap { try? DebugChatRegression.makeController(store: sampleStore, fixtures: $0) }
        }
        return DebugGallery(rawValue: id).map(galleryController)
    }

    // Pick cards and assistant cards on the real chat page, one state per id.
    private static func cardsPushed(_ id: String) -> UIViewController? {
        if id.hasPrefix("open-choice:") { return try? DebugChoiceCards.make(String(id.dropFirst("open-choice:".count))) }
        if id.hasPrefix("open-ui-card:") { return try? DebugUICards.make(String(id.dropFirst("open-ui-card:".count))) }
        if id.hasPrefix("open-operation:") { return try? DebugOperationCards.make(String(id.dropFirst("open-operation:".count))) }
        return nil
    }

    private static func galleryController(_ gallery: DebugGallery) -> UIViewController {
        switch gallery {
        case .hero: return DebugHeroGalleryViewController()
        case .groupChat: return DebugGroupChatGalleryController()
        case .groupAgent: return DebugGroupAgentGalleryController()
        case .groupPoll: return DebugGroupPollGalleryController()
        case .composer: return DebugComposerGalleryController()
        default:
            let controller = UIHostingController(rootView: DebugGalleryView(gallery: gallery, fixtures: DebugFixtures.load(store: sampleStore)))
            controller.title = gallery.title
            return controller
        }
    }
}

struct DeveloperCatalogView: View {
    var onOpen: (String) -> Void

    var body: some View {
        Form {
            Section("Components") {
                ForEach(DebugGallery.allCases) { row($0.id, $0.title, $0.symbol) }
            }
            .listRowBackground(Color.cardBackground)
            Section {
                Menu {
                    Button("In Progress") { onOpen("open-trip-view:inProgress") }
                    Button("Upcoming") { onOpen("open-trip-view:upcoming") }
                    Button("Finished") { onOpen("open-trip-view:finished") }
                } label: {
                    TileRow("Open a Trip", symbol: "suitcase", color: .accentColor) { Text("By stage") }
                }
                .tint(.primary)
                .accessibilityIdentifier("catalog-trip-view-open")
                Button("Forget Chosen Views", role: .destructive) { TripView.forgetAll() }
            } header: {
                Text("Trip Views")
            } footer: {
                Text("Open a trip by stage to check the travel, ledger and overview views. Tap the trip title to switch; the choice is remembered per trip.")
            }
            .listRowBackground(Color.cardBackground)
            Section("Screens") {
                Menu {
                    Button("By Region") { onOpen("open-login") }
                    ForEach(LoginBackdrop.allCases, id: \.self) { backdrop in
                        Button(backdrop.rawValue.replacingOccurrences(of: "-", with: " ").capitalized) { onOpen("open-login:\(backdrop.rawValue)") }
                    }
                } label: {
                    TileRow("Login", symbol: "person.crop.circle", color: .accentColor) { Text("Backdrop") }
                }
                .tint(.primary)
                row("open-onboarding", "Onboarding", "figure.walk", subtitle: "Choosing an option just closes it")
                row("open-restoring", "Restoring", "icloud.and.arrow.down", subtitle: "Loops restoring and restored; tap to close")
                Menu {
                    ForEach(PaywallCatalog.entries, id: \.id) { entry in
                        Button(entry.title) { onOpen(entry.id) }
                    }
                } label: {
                    TileRow("Paywall", symbol: "creditcard", color: .accentColor) { Text(verbatim: "\(PaywallCatalog.entries.count) entries") }
                }
                .tint(.primary)
                .accessibilityIdentifier("catalog-paywall")
                #if DEBUG
                Menu {
                    ForEach(PaywallCatalog.states, id: \.id) { state in
                        Button(state.title) { onOpen(state.id) }
                    }
                } label: {
                    TileRow("Paywall States", symbol: "creditcard.and.123", color: .accentColor) { Text(verbatim: "Local StoreKit prices") }
                }
                .tint(.primary)
                .accessibilityIdentifier("catalog-paywall-states")
                #endif
                row("open-trail-lab", "Footprint Recap", "point.bottomleft.forward.to.point.topright.scurvepath", subtitle: "Kyoto sample: replay, by day, export")
                row("open-droplet-menu", "Droplet Menu", "drop", subtitle: "Tune the + menu physics")
                row("open-widget-gallery", "Widgets", "rectangle.grid.2x2", subtitle: "Every widget family and state")
                row("open-live-activity-gallery", "Live Activity", "platter.filled.top.iphone", subtitle: "Lock Screen and Dynamic Island states")
                row("open-usage-overview", "Usage Overview", "chart.pie", subtitle: "Free, Pro and lifetime plans")
                #if DEBUG
                Menu {
                    ForEach(DebugBackupScreens.states, id: \.id) { state in
                        Button(state.title) { onOpen(state.id) }
                    }
                } label: {
                    TileRow("Backup", symbol: "externaldrive.badge.icloud", color: .accentColor) { Text(verbatim: "\(DebugBackupScreens.states.count) fixture states") }
                }
                .tint(.primary)
                .accessibilityIdentifier("catalog-backup")
                #endif
                Menu {
                    ForEach(DeveloperCatalog.captureScenes, id: \.id) { scene in
                        Button(scene.title) { onOpen(scene.id) }
                    }
                } label: {
                    TileRow("Capture Camera", symbol: "camera", color: .accentColor) { Text(verbatim: "Receipt and photo modes, sample shutter") }
                }
                .tint(.primary)
                .accessibilityIdentifier("catalog-capture-camera")
                Menu {
                    ForEach(DebugMediaViewer.states, id: \.id) { state in
                        Button(state.title) { onOpen("open-media:\(state.id)") }
                    }
                } label: {
                    TileRow("Media Viewer", symbol: "photo.on.rectangle", color: .accentColor) { Text(verbatim: "\(DebugMediaViewer.states.count) states") }
                }
                .tint(.primary)
                .accessibilityIdentifier("catalog-media-viewer")
                row("open-scan-receipt", "Scan Receipt", "viewfinder", subtitle: "Sample receipt and recognition states")
                row("open-expense-detail", "ExpenseDetail", "doc.text", subtitle: "Sample expense with a receipt")
                row("open-form-scan:filled", "Add Expense · Scanned", "doc.viewfinder", subtitle: "Reading, then filled from a sample receipt")
                row("open-form-scan:failed", "Add Expense · Scan Failed", "doc.viewfinder", subtitle: "Reading, then a failure with retry")
            }
            .listRowBackground(Color.cardBackground)
            Section {
                row("open-group-ui", "Group Chat UI Acceptance", "person.2", subtitle: "\(GroupChatAcceptance.Scenario.allCases.count) scenarios on the real chat screen")
                row("open-chat-regression", "Chat Regression", "checklist")
                row("open-card-drafts", "Card Drafts", "text.cursor", subtitle: "Stream a proposal card into the chat")
                row("open-card-drafts:nearby", "Card Drafts · Nearby", "mappin.and.ellipse", subtitle: "Place cards from invented sample places")
                row("open-weather-cards", "Weather Cards", "cloud.rain", subtitle: "Rain reminders with and without a backup")
                Menu {
                    ForEach(DebugChoiceCards.variants, id: \.self) { variant in
                        Button(variant) { onOpen("open-choice:\(variant)") }
                    }
                } label: {
                    TileRow("Pick Cards", symbol: "mappin.and.ellipse", color: .accentColor) { Text("\(DebugChoiceCards.variants.count) states") }
                }
                .tint(.primary)
                Menu {
                    ForEach(DebugUICards.variants, id: \.self) { variant in
                        Button(variant) { onOpen("open-ui-card:\(variant)") }
                    }
                } label: {
                    TileRow("Assistant Cards", symbol: "sparkles", color: .accentColor) { Text("\(DebugUICards.variants.count) states") }
                }
                .tint(.primary)
                Menu {
                    ForEach(DebugOperationCards.variants, id: \.self) { variant in
                        Button(variant) { onOpen("open-operation:\(variant)") }
                    }
                } label: {
                    TileRow("Operations", symbol: "checkmark.circle", color: .accentColor) { Text("\(DebugOperationCards.variants.count) states") }
                }
                .tint(.primary)
                Menu {
                    ForEach(DebugExpenseChangesCards.variants, id: \.self) { variant in
                        Button(variant) { onOpen("open-expense-changes:\(variant)") }
                    }
                } label: {
                    TileRow("Expense Change Card", symbol: "pencil", color: .accentColor) { Text("\(DebugExpenseChangesCards.variants.count) states") }
                }
                .tint(.primary)
                row("open-poll-composer", "Poll Composer", "chart.bar.xaxis", subtitle: "New poll sheet on a placeholder ledger")
                Menu {
                    ForEach(DeveloperCatalog.scrollScenarios, id: \.self) { scenario in
                        Button(scenario) { onOpen("open-chat-scroll:\(scenario)") }
                    }
                } label: {
                    TileRow("Scroll QA", symbol: "arrow.up.and.down", color: .accentColor) { Text("\(DeveloperCatalog.scrollScenarios.count) scenarios") }
                }
                .tint(.primary)
            } header: {
                Text("Chat QA")
            } footer: {
                Text("Everything here renders from an in-memory sample ledger, never your data.")
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
    }

    private func row(_ id: String, _ title: String, _ symbol: String, subtitle: String? = nil) -> some View {
        Button { onOpen(id) } label: {
            TileRow(title, subtitle: subtitle, symbol: symbol, color: .accentColor, chevron: true)
        }
        .tint(.primary)
        .accessibilityIdentifier(id)
    }
}

private struct DebugRestoringPreview: View {
    var fold: DisplayFold
    @State private var model = RestoringModel()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        RestoringScreen(model: model, fold: fold)
            .onTapGesture { dismiss() }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3))
                    model.done.toggle()
                }
            }
    }
}

final class DeveloperCatalogViewController: UIHostingController<DeveloperCatalogView> {
    init() {
        super.init(rootView: DeveloperCatalogView(onOpen: { _ in }))
        title = "UI Catalog"
        navigationItem.largeTitleDisplayMode = .never
        rootView = DeveloperCatalogView { [weak self] id in
            guard let self else { return }
            _ = DeveloperCatalog.open(id, from: self)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
