import Foundation

public struct JourneyRouteCache: Codable, Equatable, Sendable {
    public struct Estimate: Codable, Hashable, Sendable {
        public var times: [TravelMode: TimeInterval]
        public var noRoute: Set<TravelMode>
        public var updatedAt: Date
        public var complete: Bool

        public init(times: [TravelMode: TimeInterval] = [:], noRoute: Set<TravelMode> = [], updatedAt: Date = .now) {
            self.times = times
            self.noRoute = noRoute
            self.updatedAt = updatedAt
            complete = true
        }

        public func isFresh(at now: Date = .now) -> Bool {
            complete && (0..<86_400).contains(now.timeIntervalSince(updatedAt))
        }
    }

    public var estimates: [String: Estimate] = [:]
    public var choices: [String: TravelMode] = [:]
    public init() {}

    public func mode(for leg: JourneyMapDay.Leg) -> TravelMode? {
        if let chosen = choices[leg.preferenceKey] { return chosen }
        return estimates[leg.cacheKey].flatMap { TravelLeg.pick($0.times) }
    }

    public mutating func prune(keeping legs: [JourneyMapDay.Leg]) {
        let keys = Set(legs.map(\.cacheKey))
        let preferences = Set(legs.map(\.preferenceKey))
        estimates = estimates.filter { keys.contains($0.key) }
        choices = choices.filter { preferences.contains($0.key) }
    }
}
