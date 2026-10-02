#if DEBUG
import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct DebugView: View {
    var counts: [(String, Int)]
    var onOpen: (String) -> Void
    var onReset: () -> Void
    @State private var confirmingReset = false
    @AppStorage(AISource.debugKey) private var aiSource = AISource.cloud

    var body: some View {
        List {
            Section("AI") {
                Picker("AI 来源", selection: $aiSource) {
                    ForEach(AISource.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("ai-source")
                .onChange(of: aiSource) { _, source in
                    if source == .cloud { CloudImporter.shared.start(force: true) }
                }
                row("open-local-ai", "本地 AI", "cpu")
            }
            Section("组件") {
                ForEach(DebugGallery.allCases) { row($0.id, $0.title, $0.symbol) }
            }
            Section("页面") {
                row("open-login", "登录页（按地区）", "person.crop.circle")
                ForEach(LoginBackdrop.allCases, id: \.self) { backdrop in
                    row("open-login:\(backdrop.rawValue)", "登录页 · \(backdrop.rawValue)", "photo")
                }
                row("open-pro", "Pro 订阅", "sparkles")
                row("open-credits", "加购识别额度", "viewfinder")
                row("open-paywall-preview", "付费页预览（已登录，假价格）", "creditcard")
                row("open-ledger", "账本页", "list.bullet")
                row("open-map", "Map", "map")
                row("open-detail", "最近一笔消费详情", "doc.text.magnifyingglass")
                row("open-ledger-settings", "账本设置 / 汇率", "gearshape")
                row("open-chat", "Agent Chat", "sparkles")
                row("open-chat-regression", "聊天回归", "checklist")
                ForEach(["short-reply", "long-reply", "streaming-reply", "card", "scrolled-card", "dismiss-card"], id: \.self) { scenario in
                    row("open-chat-scroll:\(scenario)", "Scroll QA · \(scenario)", "arrow.up.and.down")
                }
                row("open-agent-settings", "应用设置", "gearshape.2")
                row("open-sync", "同步", "arrow.triangle.2.circlepath")
            }
            Section("数据") {
                ForEach(counts, id: \.0) { table, count in
                    LabeledContent(table, value: "\(count)")
                        .monospacedDigit()
                }
                Button("重置示例数据", role: .destructive) { confirmingReset = true }
                    .accessibilityIdentifier("data-reset")
                    .confirmationDialog("清空本地数据库并重新写入示例账本？", isPresented: $confirmingReset, titleVisibility: .visible) {
                        Button("重置", role: .destructive, action: onReset)
                    }
            }
        }
    }

    private func row(_ id: String, _ title: String, _ symbol: String) -> some View {
        Button { onOpen(id) } label: {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .tint(.primary)
        .accessibilityIdentifier(id)
    }
}

final class DebugViewController: UIHostingController<DebugView> {
    init() {
        super.init(rootView: DebugView(counts: [], onOpen: { _ in }, onReset: {}))
        title = "Debug"
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        render()
    }

    private func render() {
        rootView = DebugView(
            counts: (try? DebugSeed.counts(AppServices.store)) ?? [],
            onOpen: { [weak self] in self?.open($0) },
            onReset: { [weak self] in
                try? DebugSeed.reset(AppServices.store)
                self?.render()
            }
        )
    }

    func open(_ id: String) {
        if id == "open-login" || id.hasPrefix("open-login:") {
            UserDefaults.standard.set(id.split(separator: ":").dropFirst().first.map(String.init), forKey: "debug.loginBackdrop")
            return present(LoginViewController(), animated: true)
        }
        if id == "open-pro" { return present(UIHostingController(rootView: ProStoreView()), animated: true) }
        if id == "open-credits" { return present(UIHostingController(rootView: ProStoreView(purchase: .credits)), animated: true) }
        if id == "open-paywall-preview" { return present(UIHostingController(rootView: DebugPaywallPreview()), animated: true) }
        if id.hasPrefix("scan-receipt:") { return scanSampleReceipt(ledgerName: String(id.dropFirst("scan-receipt:".count))) }
        if id.hasPrefix("remote-receipt:") { return scanSampleReceipt(ledgerName: String(id.dropFirst("remote-receipt:".count)), remote: true) }
        if id.hasPrefix("seed-booking-trip:") { return seedBookingTrip(name: String(id.dropFirst("seed-booking-trip:".count))) }
        guard let controller = makeController(id) else { return }
        navigationController?.pushViewController(controller, animated: true)
        if let chat = controller as? ChatViewController, ProcessInfo.processInfo.arguments.contains("-debug-stage-photo"),
           let image = sampleReceipt().flatMap(UIImage.init(data:)) {
            chat.composer.addAttachment(image, capturedAt: .now)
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
        guard let data = sampleReceipt(),
              let ledger = ledger(named: ledgerName),
              let receipt = try? store.saveReceipt(ledgerId: ledger.id, original: data,
                                                   image: UIImage(data: data).flatMap(LedgerViewController.receiptJPEG) ?? data) else { return }
        let activity = LedgerViewController(ledger: ledger)
        navigationController?.pushViewController(activity, animated: false)
        activity.loadViewIfNeeded()
        if remote { try? FileManager.default.removeItem(at: store.receiptDirectory.appending(path: receipt.id.description)) }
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

    private func makeController(_ id: String) -> UIViewController? {
        let store = AppServices.store
        if id.hasPrefix("open-chat-scroll:") {
            return try? DebugChatScrollRegression(scenario: String(id.dropFirst("open-chat-scroll:".count)))
        }
        if let gallery = DebugGallery(rawValue: id) {
            if gallery == .hero { return DebugHeroGalleryViewController() }
            let controller = UIHostingController(rootView: DebugGalleryView(gallery: gallery, fixtures: DebugFixtures.load(store: store)))
            controller.title = gallery.title
            return controller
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
        case "open-detail":
            guard let latest = try? store.writer.read({ try LedgerStore.fetchLedgerRows($0, ledgerId: fixtures.ledger.id).first }) else { return nil }
            return ExpenseDetailViewController(expenseId: latest.id, myParticipantId: fixtures.me)
        case "open-detail-place":
            guard let row = try? store.writer.read({ try LedgerStore.fetchLedgerRows($0, ledgerId: fixtures.ledger.id).first { $0.placeId != nil } }) else { return nil }
            return ExpenseDetailViewController(expenseId: row.id, myParticipantId: fixtures.me)
        case "open-ledger-settings":
            return LedgerSettingsViewController(ledgerId: fixtures.ledger.id)
        case "open-chat":
            return try? ChatViewController(ledger: fixtures.ledger)
        case "open-chat-regression":
            return try? DebugChatRegression.makeController(store: store, fixtures: fixtures)
        case "open-agent-settings":
            return AgentSettingsViewController()
        case "open-local-ai":
            return LocalAISettingsViewController()
        case "open-sync":
            let controller = UIHostingController(rootView: SyncDebugView())
            controller.title = "同步"
            return controller
        default:
            return nil
        }
    }
}
#endif
