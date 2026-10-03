import Foundation

public enum TravelMode: String, Hashable, Sendable, Codable, CaseIterable {
    case walk, transit, car
}

public enum TravelLeg {
    static let walkOnlyBelow = 1_000.0
    static let walkUpTo = 3_000.0
    static let comfortableWalk: TimeInterval = 20 * 60
    static let transitVersusCarFactor = 1.5
    static let transitVersusCarSlack: TimeInterval = 10 * 60

    public static func modesToRequest(distance meters: Double) -> [TravelMode] {
        if meters < walkOnlyBelow { return [.walk] }
        if meters < walkUpTo { return [.walk, .transit, .car] }
        return [.transit, .car]
    }

    public static func pick(_ times: [TravelMode: TimeInterval]) -> TravelMode? {
        if let walk = times[.walk], walk <= comfortableWalk { return .walk }
        if let transit = times[.transit], let car = times[.car], transit <= car * transitVersusCarFactor + transitVersusCarSlack { return .transit }
        if times[.car] != nil { return .car }
        return times.min { $0.value < $1.value }?.key
    }
}
