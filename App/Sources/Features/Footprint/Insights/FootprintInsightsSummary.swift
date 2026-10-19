import Foundation
import LedgerDomain

struct InsightsYear: Hashable {
    var year: Int
    var trip = 0
    var everyday = 0
    var uncertain = 0
    var total: Int { trip + everyday + uncertain }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static func of(_ date: Date) -> Int { calendar.component(.year, from: date) }

    static func interval(_ year: Int) -> DateInterval? {
        calendar.date(from: DateComponents(year: year)).flatMap { calendar.dateInterval(of: .year, for: $0) }
    }
}

struct InsightsCountry: Hashable {
    var countryCode: String
    var first: LifetimeCity
    var cities: Int
}

struct InsightsShare: Hashable {
    var scene: FootprintScene
    var fraction: Double
    var seconds: TimeInterval
}

extension FootprintInsights {
    func yearCounts(for years: [Int]) -> [InsightsYear] {
        var counts = Dictionary(uniqueKeysWithValues: years.map { ($0, InsightsYear(year: $0)) })
        for (date, kind) in days {
            guard let year = Int(date.prefix(4)), counts[year] != nil else { continue }
            switch kind {
            case .trip: counts[year]?.trip += 1
            case .everyday: counts[year]?.everyday += 1
            case .uncertain: counts[year]?.uncertain += 1
            }
        }
        return years.compactMap { counts[$0] }
    }

    var sceneShares: [InsightsShare] {
        let total = sceneTime.values.reduce(0, +)
        guard total > 0 else { return [] }
        return FootprintScene.allCases.compactMap { scene in
            guard let seconds = sceneTime[scene], seconds > 0 else { return nil }
            return InsightsShare(scene: scene, fraction: seconds / total, seconds: seconds)
        }
    }
}

extension [LifetimeCity] {
    var countries: [InsightsCountry] {
        Dictionary(grouping: self, by: \.countryCode).compactMap { code, cities in
            cities.min { $0.firstAt < $1.firstAt }.map { InsightsCountry(countryCode: code, first: $0, cities: cities.count) }
        }
        .sorted { $0.first.firstAt < $1.first.firstAt }
    }
}
