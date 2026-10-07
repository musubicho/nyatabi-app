import CoreLocation
import LedgerDomain
import SwiftUI

struct TrailExpense: Identifiable, Hashable {
    var id: String
    var title: String
    var category: String
    var amount: String
    var payer: String
    var at: Date
    var latitude: Double
    var longitude: Double
    var value: Int64 = 0
}

struct TrailPlace: Hashable {
    var name: String
    var latitude: Double
    var longitude: Double
}

struct TrailTrip {
    var title: String
    var timeZone: TimeZone
    var points: [TrackPoint]
    var expenses: [TrailExpense]
    var places: [TrailPlace]
    var checkIns: [TrackWaypoint]
    var countries: Int
    let days: [TrailDay]
    let segments: [Range<Int>]
    let meters: Double

    init(title: String, timeZone: TimeZone, points: [TrackPoint], expenses: [TrailExpense], places: [TrailPlace], checkIns: [TrackWaypoint], countries: Int) {
        self.title = title
        self.timeZone = timeZone
        self.points = points
        self.expenses = expenses.sorted { $0.at < $1.at }
        self.places = places
        self.checkIns = checkIns
        self.countries = countries
        days = TrailRecap.days(points, in: timeZone)
        segments = TrailRecap.segments(points)
        meters = TrackPoint.distance(points)
    }

    func coordinate(_ index: Int) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: points[index].latitude, longitude: points[index].longitude)
    }

    func dayIndex(of point: Int) -> Int {
        days.firstIndex { $0.points.contains(point) } ?? 0
    }

    func placeName(_ latitude: Double, _ longitude: Double) -> String? {
        let here = CLLocation(latitude: latitude, longitude: longitude)
        return places.map { ($0.name, here.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude))) }
            .filter { $0.1 < 400 }
            .min { $0.1 < $1.1 }?.0
    }

    func expenses(from start: Date, to end: Date) -> [TrailExpense] {
        expenses.filter { $0.at >= start && $0.at < end }
    }

    func dayTitle(_ day: TrailDay) -> String {
        guard let date = LocalClock.instant(day.date, "12:00", timeZone.identifier) else { return day.date }
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().weekday(.abbreviated)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    func clock(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    static func distance(_ meters: Double) -> String {
        let kilometers = meters / 1_000
        return kilometers < 1 ? String(localized: "\(Int(meters.rounded())) m")
            : String(localized: "\(kilometers.formatted(.number.precision(.fractionLength(kilometers < 10 ? 1 : 0)))) km")
    }

    static func duration(_ interval: TimeInterval) -> String {
        Duration.seconds(interval).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, maximumUnitCount: 2))
    }
}

enum TrailLineStyle: String, CaseIterable, Identifiable {
    case solid, byDay, timeGradient, precision, glow, dots

    var id: String { rawValue }
    var isPro: Bool { self != .solid && self != .byDay }

    func available(pro: Bool) -> TrailLineStyle { pro || !isPro ? self : .solid }

    var title: String {
        switch self {
        case .solid: String(localized: "Solid")
        case .byDay: String(localized: "By Day")
        case .timeGradient: String(localized: "Time Gradient")
        case .precision: String(localized: "By Precision")
        case .glow: String(localized: "Glow")
        case .dots: String(localized: "Breadcrumbs")
        }
    }
}

enum TrailMotion: String, CaseIterable, Identifiable {
    case drawOn, comet, follow, realTime

    var id: String { rawValue }
    var isPro: Bool { self == .comet || self == .follow }

    func available(pro: Bool) -> TrailMotion { pro || !isPro ? self : .drawOn }

    var title: String {
        switch self {
        case .drawOn: String(localized: "Draw On")
        case .comet: String(localized: "Comet")
        case .follow: String(localized: "Follow")
        case .realTime: String(localized: "Real Time")
        }
    }

    var detail: String {
        switch self {
        case .drawOn: String(localized: "The line grows at an even pace")
        case .comet: String(localized: "Only the last stretch glows")
        case .follow: String(localized: "The camera rides along")
        case .realTime: String(localized: "Stops take as long as they did")
        }
    }
}

extension EnvironmentValues {
    @Entry var trailPro = false
}

struct TrailProBadge: View {
    var body: some View {
        Text(verbatim: "PRO")
            .font(.system(size: 10, weight: .heavy, design: .rounded))
            .foregroundStyle(Color.kin)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.kin, lineWidth: 1.2))
            .accessibilityLabel("Pro")
    }
}
