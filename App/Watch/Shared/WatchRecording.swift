import Foundation

struct WatchRecording: Codable, Equatable, Sendable {
    static let cap: TimeInterval = 4 * 3_600

    var id: UUID
    var journeyID: String?
    var startedAt: Date
    var endedAt: Date?

    var expiresAt: Date { startedAt.addingTimeInterval(Self.cap) }

    func isExpired(at now: Date) -> Bool { now >= expiresAt }

    func contains(_ point: WatchLocationPoint, now: Date) -> Bool {
        point.isValid && point.at >= startedAt && point.at <= min(endedAt ?? now.addingTimeInterval(5), now.addingTimeInterval(5))
    }
}

struct WatchRecordingState: Codable, Sendable {
    var recording: WatchRecording
    var paused: Bool
    var count: Int
    var latest: WatchLocationPoint?
    var pausedAt: Date?
    var pausedDuration: TimeInterval?
    var meters: Double?
    var distanceAnchor: WatchLocationPoint?

    var timerStart: Date { recording.startedAt.addingTimeInterval(pausedDuration ?? 0) }
    var timerPause: Date? { paused ? (pausedAt ?? latest?.at ?? recording.startedAt) : recording.endedAt }

    func elapsed(at now: Date) -> TimeInterval { max(0, (timerPause ?? now).timeIntervalSince(timerStart)) }

    mutating func setPaused(_ value: Bool, at date: Date = Date()) {
        guard paused != value else { return }
        if value { pausedAt = date }
        else {
            pausedDuration = (pausedDuration ?? 0) + max(0, date.timeIntervalSince(pausedAt ?? date))
            pausedAt = nil
        }
        paused = value
        distanceAnchor = nil
    }

    mutating func append(_ point: WatchLocationPoint) {
        guard point.isValid, point.at > (latest?.at ?? .distantPast) else { return }
        count += 1
        latest = point
        guard point.accuracy <= 50 else { return }
        guard let anchor = distanceAnchor else { distanceAnchor = point; return }
        let distance = anchor.distance(to: point)
        guard distance >= max(5, min(20, max(anchor.accuracy, point.accuracy))) else { return }
        if distance / max(1, point.at.timeIntervalSince(anchor.at)) < 350 { meters = (meters ?? 0) + distance }
        distanceAnchor = point
    }

    mutating func finish(at date: Date = Date()) {
        setPaused(false, at: date)
        recording.endedAt = date
    }
}

private extension WatchLocationPoint {
    func distance(to other: WatchLocationPoint) -> Double {
        let radians = Double.pi / 180
        let latitudeDelta = (other.latitude - latitude) * radians
        let longitudeDelta = (other.longitude - longitude) * radians
        let haversine = pow(sin(latitudeDelta / 2), 2)
            + cos(latitude * radians) * cos(other.latitude * radians) * pow(sin(longitudeDelta / 2), 2)
        return 2 * 6_371_000 * asin(min(1, sqrt(haversine)))
    }
}

struct WatchLocationCheckIn: Codable, Sendable, Identifiable {
    var id: UUID
    var journeyID: String?
    var name: String?
    var point: WatchLocationPoint

    func isValid(at now: Date) -> Bool { point.isValid && point.at <= now.addingTimeInterval(5) && (name?.count ?? 0) <= 300 }
}
