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
        case .reading(let fraction): fraction.map { String(localized: "Reading the file… \(percent($0))") } ?? String(localized: "Reading the file…")
        case .saving(let fraction): String(localized: "Saving points… \(percent(fraction))")
        case .sorting(let fraction): String(localized: "Sorting days… \(percent(fraction))")
        }
    }

    static func percent(_ fraction: Double) -> String { fraction.formatted(.percent.precision(.fractionLength(0))) }

    static func importedDays(_ days: Int) -> String { String(AttributedString(localized: "^[\(days) day](inflect: true) added").characters) }

    static func imported(points: Int, days: Int, skippedPoints: Int, updatedPoints: Int) -> String {
        var lines = [String(localized: "New points: \(points) · Recorded days: \(days)")]
        if updatedPoints > 0 { lines.append(String(localized: "Restored segment information for \(updatedPoints) existing points.")) }
        if skippedPoints > 0 { lines.append(String(localized: "Ignored \(skippedPoints) duplicate points.")) }
        return lines.joined(separator: "\n")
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

extension FootprintFormat {
    static func date(_ date: Date, scope year: Int? = nil) -> String {
        guard let year, InsightsYear.of(date) == year else { return ExpenseDates.day(date) }
        return date.formatted(.dateTime.month().day())
    }

    static func span(from start: Date, to end: Date) -> String {
        guard !Calendar.current.isDate(start, inSameDayAs: end) else { return start.formatted(.dateTime.month().day()) }
        return (min(start, end)..<max(start, end)).formatted(.interval.month().day())
    }

    static func day(_ date: String) -> String {
        LocalClock.instant(date, "12:00", TimeZone.current.identifier).map { ExpenseDates.day($0, weekday: true) } ?? date
    }

    static func days(_ dates: [String]) -> String {
        guard let first = dates.first.flatMap({ LocalClock.instant($0, "12:00", TimeZone.current.identifier) }),
              let last = dates.last.flatMap({ LocalClock.instant($0, "12:00", TimeZone.current.identifier) }), dates.count > 1 else {
            return dates.first.map(day) ?? ""
        }
        return ExpenseDates.range(first, last)
    }

    static func dayDetail(_ day: FootprintDay) -> String {
        guard day.undeterminedStays > 0 else { return day.kind.dayTitle }
        let stays = String(AttributedString(localized: "^[\(day.undeterminedStays) stay](inflect: true) not determined").characters)
        return stays + " · " + Duration.seconds(day.undeterminedSeconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }

    static func periods(_ periods: [DateInterval]) -> String? {
        guard let last = periods.last else { return nil }
        let text = period(last)
        return periods.count > 1 ? String(localized: "\(text) · \(periods.count - 1) earlier") : text
    }

    static func period(_ period: DateInterval) -> String {
        let month = Date.FormatStyle.dateTime.year().month(.abbreviated)
        if period.end >= .distantFuture { return String(localized: "Since \(period.start.formatted(month))") }
        return period.start.formatted(month) + " – " + period.end.addingTimeInterval(-1).formatted(month)
    }

    static func span(_ range: DateInterval) -> String {
        let style = Date.FormatStyle.dateTime.year().month(.abbreviated).day()
        switch (range.start <= .distantPast, range.end >= .distantFuture) {
        case (true, true): return String(localized: "All time")
        case (true, false): return String(localized: "Until \(range.end.formatted(style))")
        case (false, true): return String(localized: "Since \(range.start.formatted(style))")
        case (false, false): return (range.start..<max(range.start, range.end.addingTimeInterval(-1))).formatted(.interval.year().month(.abbreviated).day())
        }
    }
}
