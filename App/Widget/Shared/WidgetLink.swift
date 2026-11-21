import AppIntents
import Foundation
import LedgerDomain

struct WidgetLink: Hashable, Sendable {
    enum Action: String, CaseIterable, Sendable {
        case home, open, expense, scan, chat, plan, settle, pro, edit, stats, outing, outingStop
    }

    var action: Action
    var ledgerId: EntityID?
    var planId: EntityID?
    var expenseId: EntityID?

    #if DEV
    static let scheme = "nyatabi-dev"
    #else
    static let scheme = "nyatabi"
    #endif

    init(_ action: Action, ledgerId: EntityID? = nil, planId: EntityID? = nil, expenseId: EntityID? = nil) {
        self.action = action
        self.ledgerId = ledgerId
        self.planId = planId
        self.expenseId = expenseId
    }

    init?(url: URL) {
        guard url.scheme == Self.scheme, url.host() == "widget",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let path = components.path.split(separator: "/")
        guard path.count == 1, let action = Action(rawValue: String(path[0])) else { return nil }
        let items = components.queryItems ?? []
        func id(_ name: String) -> EntityID?? {
            let values = items.filter { $0.name == name }
            guard let value = values.first?.value else { return values.isEmpty ? .some(nil) : nil }
            guard values.count == 1, let id = EntityID(value) else { return nil }
            return .some(id)
        }
        guard let ledgerId = id("ledger"), let planId = id("plan"), let expenseId = id("expense") else { return nil }
        self.init(action, ledgerId: ledgerId, planId: planId, expenseId: expenseId)
    }

    var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = "widget"
        components.path = "/" + action.rawValue
        let items = [ledgerId.map { URLQueryItem(name: "ledger", value: $0.description) },
                     planId.map { URLQueryItem(name: "plan", value: $0.description) },
                     expenseId.map { URLQueryItem(name: "expense", value: $0.description) }].compactMap(\.self)
        components.queryItems = items.isEmpty ? nil : items
        guard let url = components.url else { preconditionFailure("invalid widget link \(action)") }
        return url
    }
}

enum WidgetShortcut: String, AppEnum, CaseIterable, Sendable {
    case expense, scan, chat, settle

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Action"
    static let caseDisplayRepresentations: [WidgetShortcut: DisplayRepresentation] = [
        .expense: "Add Expense",
        .scan: "Scan Receipt",
        .chat: "Ask Musubi",
        .settle: "Settle Up",
    ]

    var title: LocalizedStringResource {
        switch self {
        case .expense: "Add Expense"
        case .scan: "Scan Receipt"
        case .chat: "Ask Musubi"
        case .settle: "Settle Up"
        }
    }

    var symbol: String {
        switch self {
        case .expense: "square.and.pencil"
        case .scan: "camera.fill"
        case .chat: "bubble.left.fill"
        case .settle: "arrow.left.arrow.right"
        }
    }

    var musubi: String {
        switch self {
        case .expense: "musubi-edit"
        case .scan: "musubi-receipt"
        case .chat: "musubi-onigiri"
        case .settle: "musubi-wallet"
        }
    }

    func link(ledgerId: EntityID?) -> WidgetLink {
        switch self {
        case .expense: WidgetLink(.expense, ledgerId: ledgerId)
        case .scan: WidgetLink(.scan, ledgerId: ledgerId)
        case .chat: WidgetLink(.chat, ledgerId: ledgerId)
        case .settle: WidgetLink(.settle, ledgerId: ledgerId)
        }
    }
}

struct OpenShortcutIntent: AppIntent {
    static let title: LocalizedStringResource = "Open in Nyatabi"
    static let openAppWhenRun = true
    static let isDiscoverable = false

    @Parameter(title: "Action") var shortcut: WidgetShortcut

    init() {}

    init(_ shortcut: WidgetShortcut) {
        self.shortcut = shortcut
    }

    func perform() async throws -> some IntentResult {
        WidgetStore.post(shortcut.link(ledgerId: nil))
        await MainActor.run { NotificationCenter.default.post(name: WidgetStore.pendingPosted, object: nil) }
        return .result()
    }
}
