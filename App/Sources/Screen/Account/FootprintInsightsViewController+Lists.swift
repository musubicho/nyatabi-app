import LedgerDomain
import SwiftUI
import UIKit

extension FootprintInsightsViewController {
    func target(of item: Item) -> (() -> UIViewController?)? {
        switch item {
        case .stats, .calendar, .time: return nil
        case .year: return { nil }
        case .placeTypes: return { [weak self] in self?.placeTypesList() }
        case .country(let code): return { [weak self] in self.map { $0.citiesList(of: $0.insights.firsts.filter { $0.countryCode == code }, title: Self.country(code)) } }
        case .first(let key):
            guard let city = insights.firsts.first(where: { Self.key($0) == key }) else { return nil }
            return { FootprintBrowserViewController.day(LocalClock.string(city.firstAt, in: .current)) }
        case .allFirsts:
            return { [weak self] in
                self.map { $0.citiesList(of: $0.insights.firsts, title: $0.selectedYear == nil ? String(localized: "Cities") : String(localized: "New Cities")) }
            }
        case .edge(let edge):
            guard let day = day(of: edge) else { return nil }
            return { FootprintBrowserViewController.day(day) }
        }
    }

    func citiesList() -> UIViewController {
        citiesList(of: visited, title: String(localized: "Cities"))
    }

    func countriesList() -> UIViewController {
        let rows = visited.countries.map { country in
            FootprintInsightsListViewController.Row(
                id: country.countryCode, title: Self.country(country.countryCode),
                subtitle: String(AttributedString(localized: "^[\(country.cities) city](inflect: true)").characters),
                value: FootprintFormat.date(country.first.firstAt, scope: selectedYear), symbol: "globe.asia.australia", target: .country(country.countryCode))
        }
        let visited = visited
        return FootprintInsightsListViewController(title: String(localized: "Countries & Regions"), rows: rows) { [weak self] target in
            guard case .country(let code) = target else { return nil }
            return self?.citiesList(of: visited.filter { $0.countryCode == code }, title: Self.country(code))
        }
    }

    private var visited: [LifetimeCity] {
        let range = interval(for: range)
        return cities.filter { $0.overlaps(range) }.sorted { $0.firstAt < $1.firstAt }
    }

    private func citiesList(of cities: [LifetimeCity], title: String) -> UIViewController {
        let rows = cities.map { city in
            FootprintInsightsListViewController.Row(
                id: Self.key(city), title: FootprintPlaceNames.shared.name(city), subtitle: Self.country(city.countryCode),
                value: FootprintFormat.date(city.firstAt, scope: selectedYear), symbol: "mappin",
                target: .day(LocalClock.string(city.firstAt, in: .current)))
        }
        return FootprintInsightsListViewController(title: title, rows: rows, footer: String(localized: "Dates show the first visit.")) { target in
            guard case .day(let day) = target else { return nil }
            return FootprintBrowserViewController.day(day)
        }
    }

    private func placeTypesList() -> UIViewController {
        let total = max(1, insights.roleTime.values.reduce(0, +))
        let rows = FootprintRole.allCases.compactMap { role -> FootprintInsightsListViewController.Row? in
            guard let seconds = insights.roleTime[role], seconds > 0 else { return nil }
            return .init(id: role.rawValue, title: role.title, value: InsightsSceneBar.detail(fraction: seconds / total, seconds: seconds))
        }
        return FootprintInsightsListViewController(title: String(localized: "By Place Type"), rows: rows,
                                                   footer: String(localized: "Only supported stops are counted. Movement and gaps are excluded."))
    }

    func describe(_ edge: Edge) -> (String, String, String, String) {
        let scope = selectedYear
        func detail(_ point: GeoPoint?, _ at: Date?) -> String {
            [point.map(name), at.map { FootprintFormat.date($0, scope: scope) }].compactMap(\.self).joined(separator: " · ")
        }
        switch edge {
        case .north:
            let edge = insights.northernmost
            return (String(localized: "Northernmost"), detail(edge?.point, edge?.at), latitude(edge?.point), "location")
        case .south:
            let edge = insights.southernmost
            return (String(localized: "Southernmost"), detail(edge?.point, edge?.at), latitude(edge?.point), "location")
        case .farthest:
            let edge = insights.farthest
            return (String(localized: "Farthest from Home"), detail(edge?.point, edge?.at), TrailTrip.distance(edge?.value ?? 0), "house")
        case .longest:
            let day = insights.longestDay
            let date = day.flatMap { LocalClock.instant($0.date, "12:00", TimeZone.current.identifier) }
            return (String(localized: "Longest Day"), detail(day?.center, date), TrailTrip.distance(day?.meters ?? 0), "figure.walk")
        }
    }

    private func day(of edge: Edge) -> String? {
        switch edge {
        case .north: insights.northernmost.map { LocalClock.string($0.at, in: .current) }
        case .south: insights.southernmost.map { LocalClock.string($0.at, in: .current) }
        case .farthest: insights.farthest.map { LocalClock.string($0.at, in: .current) }
        case .longest: insights.longestDay?.date
        }
    }

    static func country(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }

    private func name(_ point: GeoPoint) -> String {
        guard let city = cities.min(by: { $0.center.meters(to: point) < $1.center.meters(to: point) }), city.center.meters(to: point) < 50_000
        else { return String(format: "%.3f, %.3f", point.latitude, point.longitude) }
        return FootprintPlaceNames.shared.name(city)
    }

    private func latitude(_ point: GeoPoint?) -> String {
        guard let point else { return "" }
        let value = abs(point.latitude).formatted(.number.precision(.fractionLength(1)))
        return point.latitude >= 0 ? String(localized: "\(value)° N") : String(localized: "\(value)° S")
    }
}

extension FootprintPlaceNames {
    func name(_ city: LifetimeCity) -> String {
        name(countryCode: city.countryCode, city: city.city, at: city.center)
    }
}
