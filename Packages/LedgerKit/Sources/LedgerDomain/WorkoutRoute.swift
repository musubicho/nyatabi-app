import Foundation

public enum WorkoutKind: String, Hashable, Sendable, Codable, CaseIterable {
    case walk, run, hike, cycle
}

public struct WorkoutRoute: Hashable, Sendable, Identifiable {
    public var id: String
    public var kind: WorkoutKind
    public var start: Date
    public var end: Date
    public var points: [TrackPoint]

    public init(id: String, kind: WorkoutKind, start: Date, end: Date, points: [TrackPoint]) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.points = points
    }

    public var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
}

public enum TrackMerge {
    public static func merge(_ own: [TrackPoint], routes: [WorkoutRoute]) -> [TrackPoint] {
        let covering = routes.filter { !$0.points.isEmpty }
        guard !covering.isEmpty else { return own }
        let kept = own.filter { point in !covering.contains { $0.interval.contains(point.at) } }
        return (kept + covering.flatMap(\.points)).sorted { $0.at < $1.at }
    }
}
