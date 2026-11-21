import Foundation

enum WatchWorkoutsSetting {
    static let key = "readWorkouts"

    static func read(_ message: [String: Any]) -> Bool? { message[key] as? Bool }

    static func payload(_ enabled: Bool) -> [String: Any] { [key: enabled] }
}
