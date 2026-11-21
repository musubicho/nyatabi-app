import ActivityKit
import Foundation
import LedgerDomain

enum TripActivityPhase: String, Codable, Hashable, Sendable {
    case upcoming, onBoard, missedDeparture, departed, dayDone
}

struct TripActivityProgress: Codable, Hashable, Sendable {
    var startedAt: Date
    var arrival: Date
    var remainingMeters: Double?
}

struct TripActivityAttributes: ActivityAttributes {
    struct Stop: Codable, Hashable, Sendable {
        var id: EntityID
        var kind: PlanKind
        var title: String
        var start: Date
        var end: Date?
    }

    enum Spend: Codable, Hashable, Sendable {
        case shown(Money, count: Int)
        case masked(currency: String, count: Int)
        case hidden
    }

    struct ContentState: Codable, Hashable, Sendable {
        var phase: TripActivityPhase
        var plan: Stop?
        var later: Stop?
        var progress: TripActivityProgress?
        var spend: Spend
        var day: Int
        var dayCount: Int
        var outingMeters: Double? = nil
    }

    var ledgerId: EntityID
    var segmentStart: Date
    var segmentEnd: Date
}
