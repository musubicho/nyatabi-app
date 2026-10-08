import Foundation
import LedgerDomain

enum TripView: String, CaseIterable, Identifiable {
    case travel, ledger, overview

    var id: String { rawValue }

    var title: String {
        switch self {
        case .travel: String(localized: "Travel")
        case .ledger: String(localized: "Ledger")
        case .overview: String(localized: "Overview")
        }
    }

    var subtitle: String {
        switch self {
        case .travel: String(localized: "Today and next stop first")
        case .ledger: String(localized: "Spending and balances first")
        case .overview: String(localized: "Everything at once")
        }
    }

    var symbol: String {
        switch self {
        case .travel: "map"
        case .ledger: "list.bullet.rectangle"
        case .overview: "square.grid.2x2"
        }
    }

    static let defaultKey = "trip.view.default"

    static func defaultTitle(_ raw: String) -> String {
        TripView(rawValue: raw)?.title ?? String(localized: "Automatic")
    }

    static func isSwitchable(_ stage: TripStage) -> Bool { stage != .finished }

    static func resolve(ledgerId: EntityID, stage: TripStage, hasPlans: Bool = true, defaults: UserDefaults = .standard) -> TripView {
        guard isSwitchable(stage) else { return .overview }
        if let chosen = defaults.string(forKey: key(ledgerId)).flatMap(TripView.init(rawValue:)) { return chosen }
        if let preferred = defaults.string(forKey: defaultKey).flatMap(TripView.init(rawValue:)) { return preferred }
        if case .inProgress = stage, !hasPlans { return .ledger }
        return .travel
    }

    static func remember(_ view: TripView, ledgerId: EntityID, defaults: UserDefaults = .standard) {
        defaults.set(view.rawValue, forKey: key(ledgerId))
    }

    static func forgetAll(defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("trip.view.ledger.") { defaults.removeObject(forKey: key) }
    }

    private static func key(_ ledgerId: EntityID) -> String { "trip.view.ledger.\(ledgerId)" }
}
