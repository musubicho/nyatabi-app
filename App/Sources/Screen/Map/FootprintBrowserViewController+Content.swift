import LedgerDomain
import UIKit

extension FootprintBrowserViewController {
    typealias Row = FootprintBrowserPanelController.Row

    var recognitionCaption: String? {
        switch recognition.phase {
        case .indexing: String(localized: "Preparing places…")
        case .resolving(let done, let total): String(localized: "Identifying places… \(done) of \(total)")
        case .failed: String(localized: "Place recognition could not finish. Tap to retry.")
        case .idle: nil
        }
    }

    func updateStatus() {
        if loadError {
            panel.apply(title: String(localized: "Footprint"), subtitle: nil,
                        rows: [Row(id: .status, section: "", title: String(localized: "Couldn't load footprint history. Tap to retry."), selectable: true)])
            return
        }
        switch scope {
        case .overview: renderOverview()
        case .city: renderCity()
        case .day: if loadedDay != nil { renderDay() }
        }
    }

    func renderOverview() {
        let range = rangeInterval
        let cities = data.cities(in: range), countries = Set(cities.map(\.countryCode)).count
        let unresolved = Set(data.visits.filter { $0.decision == .unresolved }.map(\.geocodeKey)).count
        let evidence = data.visits(in: range).filter { $0.decision == .visited }
        let staysByCity = FootprintCityStay.grouped(evidence)
        let daysByCity = Dictionary(grouping: evidence, by: { $0.cityID ?? "" }).mapValues {
            Set($0.flatMap { $0.dates(in: range) }).count
        }
        var rows: [Row] = timelineRows(data.visits(in: range))
        if let caption = recognitionCaption {
            rows.append(Row(id: .status, section: "", title: caption, selectable: !recognition.isRunning))
        } else if unresolved > 0 {
            rows.append(Row(id: .status, section: "", title: String(localized: "Locations not identified: \(unresolved)"),
                            subtitle: String(localized: "Tap to retry place recognition."), selectable: true))
        }
        let groups = Dictionary(grouping: cities, by: \.countryCode).values.sorted {
            ($0.map(\.lastAt).max() ?? .distantPast) > ($1.map(\.lastAt).max() ?? .distantPast)
        }
        for group in groups {
            for city in group.sorted(by: { $0.lastAt > $1.lastAt }) {
                let id = FootprintBrowserData.id(city), stays = staysByCity[id] ?? []
                let days = daysByCity[id] ?? 0
                let country = Locale.current.localizedString(forRegionCode: city.countryCode) ?? city.countryCode
                rows.append(Row(id: .city(id), section: country, title: displayName(city),
                                subtitle: String(localized: "Visit records: \(stays.count) · Recorded days: \(days)"),
                                detail: city.lastAt.formatted(date: .abbreviated, time: .omitted), selectable: true, symbol: "mappin"))
            }
        }
        for city in data.transitCities(in: range) {
            let id = FootprintBrowserData.id(city)
            rows.append(Row(id: .city(id), section: String(localized: "Passing Through"), title: displayName(city),
                            subtitle: String(localized: "Recorded days: \(data.days(cityID: id, range: range).count)"),
                            detail: city.lastAt.formatted(date: .abbreviated, time: .omitted), selectable: true, symbol: "tram.fill"))
        }
        if rows.isEmpty {
            rows.append(Row(id: .status, section: "", title: String(localized: "No places recorded in this time range."),
                            subtitle: String(localized: "Open Footprint Settings to import a track file or configure recording."), selectable: true))
        }
        let heading = cities.isEmpty && recognition.isRunning ? String(localized: "Identifying places…") : self.range.title
        let stays = data.visits(in: range).filter(\.hasStay).count
        panel.apply(title: heading, subtitle: rangeSummary(cities: cities.count, countries: countries, stays: stays), rows: rows)
        renderPlacesMap(cities)
    }

    func renderCity() {
        guard let id = scope.cityID, let city = selectedCity else { return }
        let range = rangeInterval
        let stays = data.stays(cityID: id, range: range), transit = data.isTransit(id)
        if expandedStay == nil { expandedStay = stays.first?.id }
        var rows: [Row] = []
        let passing = data.passingThroughDays(cityID: id, range: range)
        if transit {
            rows.append(Row(id: .countAsVisited, section: "", title: String(localized: "Stayed here after all?"), button: String(localized: "Count as Visited")))
        } else if passing > 0 {
            rows.append(Row(id: .countAsVisited, section: "", title: String(localized: "Days only passing through: \(passing)"), button: String(localized: "Count as Visited")))
        }
        for stay in stays {
            let formatter = DateIntervalFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            formatter.timeZone = stay.visits.first?.timeZone ?? .gmt
            rows.append(Row(id: .stay(stay.id), section: String(localized: "Visits"), title: formatter.string(from: stay.first, to: stay.last),
                            subtitle: String(localized: "Recorded days: \(FootprintBrowserData.dates(of: stay, in: range).count)"),
                            selectable: true, symbol: "calendar"))
            if expandedStay == stay.id {
                let zone = stay.visits.first?.timeZone ?? .gmt
                for date in FootprintBrowserData.dates(of: stay, in: range) {
                    rows.append(Row(id: .day(date), section: String(localized: "Visits"), title: dateTitle(date, zone: zone),
                                    subtitle: String(localized: "View this day's track"), selectable: true))
                }
            }
        }
        if rows.isEmpty { rows = [Row(id: .empty, section: "", title: String(localized: "No visits in this time range."))] }
        let days = data.days(cityID: id, range: range).count
        let subtitle = transit ? String(localized: "Passing through · Recorded days: \(days)") : String(localized: "Visit records: \(stays.count) · Recorded days: \(days)")
        panel.apply(title: displayName(city), subtitle: subtitle, rows: rows)
        renderCityMap(id)
    }

    func select(_ id: Row.ID) {
        switch id {
        case .city(let id):
            pushScope(.city(id))
        case .stay(let id):
            expandedStay = id
            renderCity()
        case .day(let date):
            guard let id = scope.cityID else { return }
            let zone = data.visits.last { $0.cityID == id && $0.dates.contains(date) }?.timeZone.identifier ?? TimeZone.gmt.identifier
            pushScope(.day(id, date, zone))
        case .visit(let id):
            if let cityID = data.visits.first(where: { $0.id == id })?.cityID { pushScope(.city(cityID)) }
        case .countAsVisited:
            if let id = scope.cityID { decide(id, .visited) }
        case .status:
            if data.stats.points == 0 {
                close()
            } else {
                loadError = false
                loadedRevision = nil
                recognition.start(store: recorder.store)
                setNeedsUpdateProperties()
            }
        case .boundary(let index): focusBoundary(index)
        case .reviewAnalysis: reviewDayAnalysis()
        case .gap, .empty, .classification: break
        }
    }

    func menu(for id: Row.ID) -> UIMenu? {
        guard scope == .overview, case .city(let cityID) = id else { return nil }
        let action = data.isTransit(cityID)
            ? UIAction(title: String(localized: "Count as Visited"), musubi: "checkmark.seal") { [weak self] _ in self?.decide(cityID, .visited) }
            : UIAction(title: String(localized: "Mark as Passing Through"), musubi: "tram.fill") { [weak self] _ in self?.decide(cityID, .transit) }
        return UIMenu(children: [action])
    }

    private func decide(_ cityID: String, _ decision: FootprintVisit.Decision) {
        guard let city = data.place(cityID) else { return }
        do {
            try recorder.store.decideVisits(countryCode: city.countryCode, city: city.city, decision: decision)
            recorder.noteImported()
        } catch {
            let alert = UIAlertController(title: String(localized: "Couldn't update this place."), message: error.localizedDescription, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            panelNavigationController.present(alert, animated: true)
        }
    }

}
