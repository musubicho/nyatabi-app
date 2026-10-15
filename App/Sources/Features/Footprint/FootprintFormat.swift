import CoreLocation
import CoreMotion
import Foundation
import LedgerDomain

enum FootprintFormat {
    static func totals(_ summary: LifetimeSummary) -> String {
        let kilometers = (summary.meters / 1_000).formatted(.number.precision(.fractionLength(0)))
        return String(AttributedString(localized: "^[\(summary.cities.count) city](inflect: true) · ^[\(summary.countries) country](inflect: true) · \(kilometers) km").characters)
    }

    static func places(_ places: [FrequentPlace]) -> String {
        let names = places.filter { $0.state == .confirmed }.map(\.title)
        let pending = places.filter { $0.state == .suggested }.count
        let suggestions = pending == 0 ? nil : String(AttributedString(localized: "^[\(pending) suggestion](inflect: true)").characters)
        guard !names.isEmpty else { return suggestions ?? String(localized: "None yet") }
        return ([names.formatted(.list(type: .and, width: .narrow))] + [suggestions].compactMap(\.self)).joined(separator: " · ")
    }

    static func importing(_ phase: FootprintImporter.Phase?) -> String {
        switch phase {
        case nil: String(localized: "Google Maps Timeline, GPX or GeoJSON")
        case .reading: String(localized: "Reading the file…")
        case .saving(let fraction): String(localized: "Importing… \(fraction.formatted(.percent.precision(.fractionLength(0))))")
        }
    }

    static func imported(points: Int, days: Int, skippedDays: Int) -> String {
        let dayText = String(AttributedString(localized: "^[\(days) day](inflect: true)").characters)
        guard skippedDays > 0 else { return String(localized: "Added \(points.formatted()) points across \(dayText).") }
        let skipped = String(AttributedString(localized: "^[\(skippedDays) day](inflect: true)").characters)
        return String(localized: "Added \(points.formatted()) points across \(dayText). Skipped \(skipped) this iPhone already recorded.")
    }

    static func motion(_ status: CMAuthorizationStatus) -> String {
        switch status {
        case .authorized: String(localized: "Allowed")
        case .notDetermined: String(localized: "Not Asked")
        default: String(localized: "Off")
        }
    }
}

extension FrequentPlace {
    var title: String { name ?? kind.title }
}

extension FrequentPlace.Kind {
    var title: String {
        switch self {
        case .home: String(localized: "place.kind.home", defaultValue: "Home")
        case .work: String(localized: "Work")
        case .other: String(localized: "Other Place")
        }
    }

    var symbol: String { self == .home ? "house" : "mappin" }
}

extension TrackPrecision {
    var title: String {
        switch self {
        case .saver: String(localized: "Battery Saver")
        case .fine: String(localized: "Fine")
        }
    }
}

extension CLAuthorizationStatus {
    var title: String {
        switch self {
        case .authorizedAlways: String(localized: "Always")
        case .authorizedWhenInUse: String(localized: "While Using")
        case .notDetermined: String(localized: "Not Asked")
        default: String(localized: "Off")
        }
    }
}

struct LifetimeReloadGate {
    enum Decision: Equatable {
        case load(refit: Bool)
        case wait(TimeInterval)
        case none
    }

    var interval: TimeInterval = 30
    private var loaded: (revision: Int, range: Int)?
    private var loadedAt = Date.distantPast

    mutating func decide(revision: Int, range: Int, now: Date) -> Decision {
        let refit = loaded.map { $0.range != range } ?? true
        if !refit {
            guard loaded?.revision != revision else { return .none }
            let elapsed = now.timeIntervalSince(loadedAt)
            if elapsed < interval { return .wait(interval - elapsed) }
        }
        loaded = (revision, range)
        loadedAt = now
        return .load(refit: refit)
    }
}
