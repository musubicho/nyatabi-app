import Foundation

struct WatchJourneySnapshot: Codable, Equatable, Sendable {
    var updatedAt: Date
    var journeys: [WatchJourney]
    var recordingAccess: WatchRecordingAccess?

    static let empty = WatchJourneySnapshot(updatedAt: .distantPast, journeys: [])

    func journey(id: String?, at now: Date = Date()) -> WatchJourney? {
        if let id, let selected = journeys.first(where: { $0.id == id }) { return selected }
        return journeys.first(where: { $0.includes(now) }) ?? journeys.first
    }
}

struct WatchRecordingAccess: Codable, Equatable, Sendable {
    var active: Bool
    var expiresAt: Date?

    func allowsRecording(at now: Date = Date()) -> Bool { active && (expiresAt.map { now < $0 } ?? true) }
}

struct WatchJourney: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var timeZone: String
    var startsOn: String?
    var endsOn: String?
    var plans: [WatchJourneyPlan]

    var zone: TimeZone { TimeZone(identifier: timeZone) ?? .current }

    func day(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = zone
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: date)
    }

    func includes(_ date: Date) -> Bool {
        let today = day(date)
        return startsOn.map { $0 <= today } == true && endsOn.map { $0 >= today } == true
    }

    func today(at now: Date) -> [WatchJourneyPlan] {
        plans.filter { $0.localDate == day(now) || ($0.kind == .lodging && $0.start.map { $0 <= now } == true && $0.end.map { $0 > now } == true) }
    }

    func next(at now: Date) -> WatchJourneyPlan? {
        let timed = plans.filter { $0.start != nil }.sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
        return timed.first(where: { $0.start.map { $0 >= now } == true })
            ?? timed.last(where: { $0.end.map { $0 > now } == true })
            ?? plans.first(where: { $0.start == nil && $0.localDate >= day(now) })
    }
}

struct WatchJourneyPlan: Codable, Hashable, Sendable, Identifiable {
    enum Kind: String, Codable, Hashable, Sendable { case flight, train, bus, lodging, meal, sight, other }

    var id: String
    var kind: Kind
    var title: String
    var localDate: String
    var localTime: String?
    var start: Date?
    var end: Date?
    var timeZone: String
    var place: String?
    var address: String?
    var destination: String?
    var confirmation: String?
    var note: String?

    var icon: String {
        switch kind {
        case .flight: "musubi-plane"
        case .train: "musubi-train"
        case .bus: "musubi-bus"
        case .lodging: "musubi-lodging"
        case .meal: "musubi-ramen"
        case .sight: "musubi-sight"
        case .other: "musubi-calendar"
        }
    }
}
