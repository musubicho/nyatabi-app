import Foundation

extension FootprintPlan {
    public static func isAtHome(_ point: GeoPoint, places: [FrequentPlace], now: Date) -> Bool {
        places.contains { $0.state == .confirmed && $0.isHome(at: now) && $0.contains(point) }
    }

    public static let leavingAccuracy: Double = 50

    public static func hasLeftHome(_ point: GeoPoint, accuracy: Double, places: [FrequentPlace], now: Date) -> Bool {
        guard accuracy >= 0, accuracy <= leavingAccuracy else { return false }
        return !places.contains { $0.state == .confirmed && $0.isHome(at: now) && point.meters(to: $0.center) <= $0.radius + accuracy }
    }

    public static func outingShouldStop(_ session: ManualSession, at point: GeoPoint?, leftHome: Bool, places: [FrequentPlace], inTrip: Bool, now: Date) -> Bool {
        if now.timeIntervalSince(session.startsAt) >= outingCap { return true }
        guard !inTrip, leftHome, let point else { return false }
        return isAtHome(point, places: places, now: now)
    }
}
