import LedgerDomain
import LedgerPersistence
import MapKit

enum JourneyMapSelection: Hashable {
    case event(String), idea(EntityID), expense(EntityID)
}

struct JourneyMapMarker: Identifiable {
    var place: Place
    var events: [JourneyMapDay.Event] = []
    var ideas: [Plan] = []
    var expenses: [LedgerRow] = []
    var id: String { "\(place.latitude),\(place.longitude)" }
    var selections: [JourneyMapSelection] {
        events.map { .event($0.id) } + ideas.map { .idea($0.id) } + expenses.map { .expense($0.id) }
    }
    var numbers: [Int] { Array(Set(events.compactMap(\.number))).sorted() }
    var label: String {
        (events.map { $0.plan.title + " · " + $0.date + " · " + $0.roleLabel }
         + ideas.map(\.title) + expenses.map { $0.merchant + " · " + $0.total.formatted }).joined(separator: ", ")
    }
}

extension JourneyMapModel {
    func markers(date: String?, ideas showIdeas: Bool = false, expenses showExpenses: Bool = false) -> [JourneyMapMarker] {
        let events = (date.flatMap(day).map { [$0] } ?? (date == nil ? days : [])).flatMap(\.located)
        var grouped: [String: JourneyMapMarker] = [:]
        func key(_ place: Place) -> String { "\(place.latitude),\(place.longitude)" }
        for event in events {
            guard let place = event.place else { continue }
            let id = key(place)
            if grouped[id] == nil { grouped[id] = JourneyMapMarker(place: place) }
            grouped[id]?.events.append(event)
        }
        if showIdeas {
            for plan in ideas {
                guard let place = plan.placeId.flatMap({ places[$0] }) else { continue }
                let id = key(place)
                if grouped[id] == nil { grouped[id] = JourneyMapMarker(place: place) }
                grouped[id]?.ideas.append(plan)
            }
        }
        if showExpenses {
            for row in expenses where date == nil || expenseDate(row) == date {
                guard let place = row.placeId.flatMap({ places[$0] }) else { continue }
                // An expense belongs to its plan's summary, unless its own place differs.
                if let planId = row.planId, events.contains(where: { $0.plan.id == planId && $0.place?.id == place.id }) { continue }
                let id = key(place)
                if grouped[id] == nil { grouped[id] = JourneyMapMarker(place: place) }
                grouped[id]?.expenses.append(row)
            }
        }
        return grouped.values.sorted { $0.id < $1.id }
    }

    func tripDay(_ date: String) -> Int? {
        guard let start = ledger.startsOn, let end = ledger.endsOn, start <= date, date <= end,
              let index = LocalClock.days(from: start, to: date) else { return nil }
        return index + 1
    }

    func dayBadge(_ date: String) -> String {
        if let day = tripDay(date) { return String(localized: "D\(day)") }
        return LocalClock.day(date).flatMap(Calendar.current.date(from:))?.formatted(.dateTime.month(.defaultDigits).day()) ?? date
    }

    func dayBadges(_ events: [JourneyMapDay.Event]) -> String? {
        let dates = Array(Set(events.filter { $0.plan.kind != .lodging }.map(\.date))).sorted()
        guard let first = dates.first, let last = dates.last else { return nil }
        return dates.count > 2 ? "\(dayBadge(first))–\(dayBadge(last))" : dates.map(dayBadge).joined(separator: "·")
    }
}

extension Place {
    var mapCoordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    func mapMidpoint(to other: Place) -> CLLocationCoordinate2D {
        let first = MKMapPoint(mapCoordinate), second = MKMapPoint(other.mapCoordinate)
        return MKMapPoint(x: (first.x + second.x) / 2, y: (first.y + second.y) / 2).coordinate
    }
}

enum JourneyMapCamera {
    static func rect(for places: [Place]) -> MKMapRect? { rect(for: places.map(\.mapCoordinate)) }

    static func rect(for coordinates: [CLLocationCoordinate2D]) -> MKMapRect? {
        guard let first = coordinates.first else { return nil }
        let minimum = MKMapPointsPerMeterAtLatitude(first.latitude) * (coordinates.count == 1 ? 750 : 300)
        let world = MKMapRect.world.width
        let points = coordinates.map {
            let point = MKMapPoint($0)
            return MKMapPoint(x: point.x.truncatingRemainder(dividingBy: world), y: point.y)
        }
        let xs = points.map(\.x).sorted()
        var start = xs[0]
        var largestGap = 0.0
        for index in xs.indices {
            let next = index + 1 < xs.count ? xs[index + 1] : xs[0] + world
            if next - xs[index] > largestGap { largestGap = next - xs[index]; start = xs[(index + 1) % xs.count] }
        }
        var rect = MKMapRect.null
        for point in points {
            let x = point.x < start ? point.x + world : point.x
            rect = rect.union(MKMapRect(x: x, y: point.y, width: 1, height: 1))
        }
        return rect.insetBy(dx: -max(rect.width * 0.15, minimum), dy: -max(rect.height * 0.15, minimum))
    }
}

extension JourneyMapDay.Event {
    var roleLabel: String {
        switch role {
        case .visit: instant == nil ? String(localized: "Time not set") : PlanStyle.label(for: plan.kind)
        case .departure: String(localized: "Departure")
        case .arrival: String(localized: "Arrival")
        case .checkIn: String(localized: "Check-in")
        case .checkOut: String(localized: "Check-out")
        case .stay: String(localized: "Staying here")
        }
    }
}
