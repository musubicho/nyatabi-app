import Foundation
import LedgerDomain

enum TripActivityLog {
    private static let keep: TimeInterval = 3 * 86_400

    static func requested(_ segment: DateInterval) -> Bool { stamps("liveActivity.requested")[key(segment)] != nil }

    static func markRequested(_ segment: DateInterval) { mark("liveActivity.requested", key(segment), at: segment.end) }

    static func forget(_ segment: DateInterval) {
        var values = stamps("liveActivity.requested")
        guard values.removeValue(forKey: key(segment)) != nil else { return }
        UserDefaults.standard.set(values, forKey: "liveActivity.requested")
    }

    static func forgetRequests() { UserDefaults.standard.removeObject(forKey: "liveActivity.requested") }

    static func reminded(_ id: EntityID) -> Bool { stamps("liveActivity.reminded")[id.description] != nil }

    static func markReminded(_ id: EntityID) { mark("liveActivity.reminded", id.description, at: Date()) }

    static func closed(_ day: TripActivityDay) -> Bool { stamps("liveActivity.closed")[key(day)] != nil }

    static func close(_ day: TripActivityDay) { mark("liveActivity.closed", key(day), at: day.end) }

    private static func key(_ segment: DateInterval) -> String {
        "\(Int(segment.start.timeIntervalSince1970))-\(Int(segment.end.timeIntervalSince1970))"
    }

    private static func key(_ day: TripActivityDay) -> String { key(DateInterval(start: day.start, end: day.end)) }

    private static func stamps(_ name: String) -> [String: Double] {
        UserDefaults.standard.dictionary(forKey: name) as? [String: Double] ?? [:]
    }

    private static func mark(_ name: String, _ key: String, at date: Date) {
        let cutoff = Date().addingTimeInterval(-keep).timeIntervalSince1970
        var values = stamps(name).filter { $0.value >= cutoff }
        values[key] = date.timeIntervalSince1970
        UserDefaults.standard.set(values, forKey: name)
    }
}
