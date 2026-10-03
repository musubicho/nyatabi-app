import Foundation

public struct PlanRoute: Hashable, Sendable, Codable {
    public struct Stop: Hashable, Sendable, Codable {
        public var item: Int
        public var place: Candidate?

        public init(item: Int, place: Candidate?) {
            self.item = item
            self.place = place
        }
    }

    public struct Leg: Hashable, Sendable, Codable {
        public var from: Int
        public var to: Int
        public var times: [TravelMode: TimeInterval]
        public var noRoute: Set<TravelMode>
        public var chosen: TravelMode?

        public init(from: Int, to: Int, times: [TravelMode: TimeInterval] = [:], noRoute: Set<TravelMode> = [], chosen: TravelMode? = nil) {
            self.from = from
            self.to = to
            self.times = times
            self.noRoute = noRoute
            self.chosen = chosen
        }

        public var mode: TravelMode? { chosen.flatMap { times[$0] == nil ? nil : $0 } ?? TravelLeg.pick(times) }
    }

    public var stops: [Stop]
    public var legs: [Leg]

    public init(stops: [Stop] = [], legs: [Leg] = []) {
        self.stops = stops
        self.legs = legs
    }

    public func pendingItems(_ items: [PlanProposal.Item]) -> [Int] {
        let resolved = Set(stops.filter { $0.place != nil }.map(\.item))
        return items.indices.filter { items[$0].place != nil && !resolved.contains($0) }
    }

    public mutating func resolve(_ found: [Stop]) {
        let items = Set(found.map(\.item))
        stops = stops.filter { $0.place != nil && !items.contains($0.item) } + found
    }

    public static func order(_ items: [PlanProposal.Item], resolved: [Int]) -> [Int] {
        func key(_ index: Int) -> (Int, String, Int, String, Int) {
            let item = items[index]
            return (item.startDate == nil ? 1 : 0, item.startDate ?? "", item.startTime == nil ? 1 : 0, item.startTime ?? "", index)
        }
        return resolved.filter(items.indices.contains).sorted { key($0) < key($1) }
    }

    public static func legsBetween(_ items: [PlanProposal.Item], order: [Int]) -> [Leg] {
        zip(order, order.dropFirst()).compactMap { from, to in
            guard let day = items[from].startDate, items[to].startDate == day else { return nil }
            return Leg(from: from, to: to)
        }
    }
}
