import Foundation

struct WatchLocationPoint: Codable, Equatable, Sendable {
    var at: Date
    var latitude: Double
    var longitude: Double
    var accuracy: Double

    var isValid: Bool {
        at.timeIntervalSince1970.isFinite && latitude.isFinite && longitude.isFinite && accuracy.isFinite
            && (-90...90).contains(latitude) && (-180...180).contains(longitude) && (0...1_000).contains(accuracy)
    }
}

struct WatchLocationCapture: Codable, Equatable, Sendable {
    var id: UUID
    var startsAt: Date
    var expiresAt: Date
    var endsAt: Date?

    func contains(_ point: WatchLocationPoint, now: Date) -> Bool {
        point.isValid && point.at >= startsAt && point.at < min(endsAt ?? expiresAt, expiresAt)
            && point.at <= now.addingTimeInterval(5)
    }
}

struct WatchLocationCommand: Codable, Equatable, Sendable {
    var issuedAt: Date
    var armed: Bool
    var capture: WatchLocationCapture?
}

struct WatchLocationBatch: Codable, Sendable {
    var id: UUID
    var captureID: UUID
    var points: [WatchLocationPoint]
    var recording: WatchRecording?
}

struct WatchLocationStatus: Codable, Sendable {
    enum State: String, Codable { case off, needsOpen, needsPermission, ready, recording, paused, failed }
    var state: State
    var captureID: UUID?
    var at: Date
}

enum WatchLocationPolicy {
    static let freshness: TimeInterval = 180
    static let lease: TimeInterval = 15 * 60
    static let history: TimeInterval = 24 * 60 * 60

    static func requestsWatch(enabled: Bool, background: Bool, fine: Bool, always: Bool, live: Bool) -> Bool {
        enabled && background && fine && always && !live
    }

    static func canHandOff(requested: Bool, latestFix: Date?, now: Date) -> Bool {
        guard requested, let latestFix else { return false }
        return (-5..<freshness).contains(now.timeIntervalSince(latestFix))
    }

    static func canReport(currentCapture: Bool, background: Bool, live: Bool, watchFix: Date, phoneFix: Date, now: Date) -> Bool {
        currentCapture && background && !live && watchFix > phoneFix
            && (-5..<freshness).contains(now.timeIntervalSince(watchFix))
    }
}
