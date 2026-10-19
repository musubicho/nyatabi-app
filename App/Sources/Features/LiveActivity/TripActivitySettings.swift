import Foundation

enum TripActivitySettings {
    static let changed = Notification.Name("TripActivitySettings.changed")
    static let reminderChoices = [10, 15, 30]

    static var showsDuringTrips: Bool {
        get { flag("liveActivity.showsDuringTrips", default: true) }
        set { store(newValue, "liveActivity.showsDuringTrips") }
    }

    static var showsSpend: Bool {
        get { flag("liveActivity.showsSpend", default: true) }
        set { store(newValue, "liveActivity.showsSpend") }
    }

    static var departureReminder: Bool {
        get { flag("liveActivity.departureReminder", default: true) }
        set { store(newValue, "liveActivity.departureReminder") }
    }

    static var reminderMinutes: Int {
        get { (UserDefaults.standard.object(forKey: "liveActivity.reminderMinutes") as? Int).flatMap { reminderChoices.contains($0) ? $0 : nil } ?? 15 }
        set { store(newValue, "liveActivity.reminderMinutes") }
    }

    static var liveDistance: Bool {
        get { flag("liveActivity.liveDistance", default: false) }
        set { store(newValue, "liveActivity.liveDistance") }
    }

    private static func flag(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }

    private static func store(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        NotificationCenter.default.post(name: changed, object: nil)
    }
}
