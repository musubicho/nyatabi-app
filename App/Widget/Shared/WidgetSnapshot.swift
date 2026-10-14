import Foundation
import LedgerDomain

struct WidgetSnapshot: Codable, Hashable, Sendable {
    struct Pro: Codable, Hashable, Sendable {
        var active: Bool
        var expiresAt: Date?

        func isActive(at date: Date) -> Bool { active && (expiresAt.map { date < $0 } ?? true) }
    }

    var pro: Pro
    var autoOrder: [EntityID]
    var ledgers: [WidgetLedger]

    static let empty = WidgetSnapshot(pro: Pro(active: false), autoOrder: [], ledgers: [])

    func ledger(_ id: EntityID) -> WidgetLedger? { ledgers.first { $0.id == id } }
}

struct WidgetLedger: Codable, Hashable, Sendable, Identifiable {
    struct Latest: Codable, Hashable, Sendable {
        var title: String
        var amount: Money
    }

    struct Balance: Codable, Hashable, Sendable {
        var net: Money
        var counterpart: String?
        var others: Int
    }

    var id: EntityID
    var name: String
    var isTrip: Bool
    var startsOn: String?
    var endsOn: String?
    var timeZone: String
    var currency: String
    var locked: Bool
    var approximate = false
    var day: String
    var todayTotal: Int64 = 0
    var todayCount = 0
    var month: String
    var monthTotal: Int64 = 0
    var total: Int64 = 0
    var latest: Latest?
    var balance: Balance?
    var plans: [WidgetPlan] = []

    var zone: TimeZone { TimeZone(identifier: timeZone) ?? .current }

    func stage(at date: Date) -> TripStage? {
        TripStage(startsOn: startsOn, endsOn: endsOn, zone: zone, now: date)
    }

    func money(_ minor: Int64) -> Money { Money(minor: minor, currency: currency) }

    func today(at date: Date) -> (total: Money, count: Int, latest: Latest?) {
        guard LocalClock.string(date, in: zone) == day else { return (money(0), 0, nil) }
        return (money(todayTotal), todayCount, latest)
    }

    func monthTotal(at date: Date) -> Money {
        String(LocalClock.string(date, in: zone).prefix(7)) == month ? money(monthTotal) : money(0)
    }
}

struct WidgetPlan: Codable, Hashable, Sendable, Identifiable {
    var id: EntityID
    var kind: PlanKind
    var title: String
    var start: Date
    var localDate: String
    var localTime: String
    var route: String?
}

enum WidgetStore {
    static let group = "group.dev.innei.musubicho"
    static let reloadKind = "dev.innei.musubicho.widget"
    static let autoPickKey = "widget.autoPick"
    static let homeAmountsKey = "widget.showAmounts.home"
    static let lockAmountsKey = "widget.showAmounts.lock"
    static let pendingLinkKey = "widget.pendingLink"
    static let pendingPosted = Notification.Name("widgetPendingLinkPosted")

    static var defaults: UserDefaults { UserDefaults(suiteName: group) ?? .standard }

    static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("Widget", isDirectory: true)
            .appendingPathComponent("snapshot.json")
    }

    static func read() -> WidgetSnapshot {
        guard let url = fileURL, let data = try? Data(contentsOf: url),
              let snapshot = try? decoder.decode(WidgetSnapshot.self, from: data) else { return .empty }
        return snapshot
    }

    @discardableResult
    static func write(_ snapshot: WidgetSnapshot) throws -> Bool {
        guard let url = fileURL else { return false }
        let data = try encoder.encode(snapshot)
        if let current = try? Data(contentsOf: url), current == data { return false }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return true
    }

    static var showsHomeAmounts: Bool {
        get { defaults.object(forKey: homeAmountsKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: homeAmountsKey) }
    }

    static var showsLockAmounts: Bool {
        get { defaults.object(forKey: lockAmountsKey) as? Bool ?? false }
        set { defaults.set(newValue, forKey: lockAmountsKey) }
    }

    static var autoPick: EntityID? {
        get { defaults.string(forKey: autoPickKey).flatMap(EntityID.init) }
        set { defaults.set(newValue?.description, forKey: autoPickKey) }
    }

    static func post(_ link: WidgetLink) { defaults.set(link.url.absoluteString, forKey: pendingLinkKey) }

    static func takePending() -> WidgetLink? {
        guard let raw = defaults.string(forKey: pendingLinkKey) else { return nil }
        defaults.removeObject(forKey: pendingLinkKey)
        return URL(string: raw).flatMap(WidgetLink.init(url:))
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}
