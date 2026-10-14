import Foundation

public enum MotionState: Hashable, Sendable {
    case moving
    case still(GeoPoint)
    case atPlace(EntityID)
}

public enum MotionEvent: Hashable, Sendable {
    case fix(GeoPoint, accuracy: Double)
    case stationary(for: TimeInterval, at: GeoPoint)
    case movingDetected
    case visitArrived(GeoPoint)
    case visitDeparted
    case paused(GeoPoint)
    case fenceExited
}

public struct MotionContext: Hashable, Sendable {
    public var everyday: Bool
    public var pauseWhenStill: Bool
    public var liveSharing: Bool
    public var places: [FrequentPlace]

    public init(everyday: Bool, pauseWhenStill: Bool, liveSharing: Bool, places: [FrequentPlace]) {
        self.everyday = everyday
        self.pauseWhenStill = pauseWhenStill
        self.liveSharing = liveSharing
        self.places = places
    }

    func place(at point: GeoPoint) -> FrequentPlace? {
        guard everyday else { return nil }
        return places.first { $0.state == .confirmed && $0.contains(point) }
    }
}

public enum FootprintMotion {
    public static let stillAfter: TimeInterval = 10 * 60
    public static let stillFenceRadius: Double = 150
    public static let leaveDistance: Double = 200

    public static func next(_ state: MotionState, _ event: MotionEvent, _ context: MotionContext) -> MotionState {
        guard !context.liveSharing else { return .moving }
        switch state {
        case .atPlace(let id):
            guard context.everyday, let place = context.places.first(where: { $0.id == id && $0.state == .confirmed }) else { return .moving }
            switch event {
            case .fenceExited, .visitDeparted: return .moving
            case .fix(let point, let accuracy): return place.center.meters(to: point) - accuracy > place.radius ? .moving : state
            default: return state
            }
        case .still(let anchor):
            guard context.pauseWhenStill else { return moving(after: event, context) }
            switch event {
            case .fenceExited, .visitDeparted, .movingDetected: return .moving
            case .fix(let point, let accuracy):
                if let place = context.place(at: point) { return .atPlace(place.id) }
                return point.meters(to: anchor) - accuracy > leaveDistance ? .moving : state
            default: return state
            }
        case .moving:
            return moving(after: event, context)
        }
    }

    private static func moving(after event: MotionEvent, _ context: MotionContext) -> MotionState {
        let point: GeoPoint
        let pauses: Bool
        switch event {
        case .fix(let at, _): point = at; pauses = false
        case .visitArrived(let at), .paused(let at): point = at; pauses = true
        case .stationary(let duration, let at): point = at; pauses = duration >= stillAfter
        case .movingDetected, .visitDeparted, .fenceExited: return .moving
        }
        if let place = context.place(at: point) { return .atPlace(place.id) }
        return pauses && context.pauseWhenStill ? .still(point) : .moving
    }
}
