import AgentClient
import Foundation

// A show_card message's payload: what the harness wrote (head, compiled program, data, first tree and hooks) and what the app
// recorded on it since (the last tree and hooks, the bound settings the user changed, the submit, the device that made it).
struct UICardPayload: Decodable {
    struct Head: Codable, Equatable {
        var icon: String?
        var eyebrow: String?
        var title: String?
    }

    struct Change: Decodable, Equatable {
        var id: String
        var from: String?
        var to: String
        var at: String?
    }

    struct Submitted: Decodable {
        var summary: String?
        var at: String?
    }

    var head: Head
    var program: String
    var data: AgentValue?
    var tree: [CardSession.Node]
    var hooks: AgentValue?
    // Only OpenScreen buttons: drawn as one line with its button, like the old open_screen card.
    var compact: Bool?
    var changes: [Change]?
    var submitted: Submitted?
    var device: String?

    static func decode(_ payload: String?) -> UICardPayload? {
        payload.flatMap { try? JSONDecoder().decode(Self.self, from: Data($0.utf8)) }
    }

    // The card icons the harness offers (showCard.ts CARD_ICONS), by the symbol MusubiIcon draws each one's asset for.
    static let symbols: [String: String] = [
        "sparkle": "sparkles", "settings": "gearshape", "footprint": "point.bottomleft.forward.to.point.topright.scurvepath",
        "battery": "battery.75percent", "wallet": "yensign", "stats": "chart.pie", "live-activity": "platter.filled.top.iphone",
        "widgets": "rectangle.grid.2x2", "calendar": "calendar", "map": "map", "pin": "mappin", "rain": "cloud.rain",
        "backup": "icloud.and.arrow.up", "privacy": "hand.raised", "memory": "bookmark", "ledger": "book.closed", "clock": "clock",
        "lock": "lock", "language": "globe", "suitcase": "suitcase",
    ]

    var symbol: String { head.icon.flatMap { Self.symbols[$0] } ?? "sparkles" }

    var submittedAt: Date? { submitted?.at.flatMap { try? Date($0, strategy: .iso8601) } }
}

// The words a settled card and its submit bubble use, built from what the app recorded, without running the card.
enum UICardSummary {
    struct Line: Equatable {
        let title: String
        let from: String
        let to: String
    }

    static func lines(_ changes: [UICardPayload.Change]) -> [Line] {
        changes.map { Line(title: SettingsLabels.title($0.id), from: SettingsLabels.value($0.id, $0.from), to: SettingsLabels.value($0.id, $0.to)) }
    }

    static func heading(_ count: Int) -> String { String(localized: "Changed \(count) settings") }

    static func status(_ date: Date?) -> String {
        guard let date else { return String(localized: "Submitted") }
        return String(localized: "Submitted · \(date.formatted(date: .omitted, time: .shortened))")
    }

    // The user's bubble for a submit: the card's own summary, then what the user changed on it; the button's label when there is neither.
    static func bubble(summary: String?, changes: [UICardPayload.Change], label: String) -> String {
        let changed = lines(changes).map { String(localized: "\($0.title) → \($0.to)") }.joined(separator: String(localized: ", "))
        let parts = [summary?.trimmingCharacters(in: .whitespacesAndNewlines), changed].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? label : parts.joined(separator: "\n")
    }
}
