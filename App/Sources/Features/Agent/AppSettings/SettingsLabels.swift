import Foundation
import LedgerDomain

// What the settings change card shows for a setting and its values: the words its settings screen uses.
enum SettingsLabels {
    static func title(_ id: String) -> String {
        switch id {
        case "profile.displayName": String(localized: "Name")
        case "lobehub.model": String(localized: "Model")
        case "groupSuggestions.enabled": String(localized: "Show Musubi suggestions in group chats")
        case "tripView.default": String(localized: "Trip Home")
        case "footprint.tripDefault": String(localized: "Footprint · During Trips")
        case "footprint.everyday": String(localized: "Footprint · Everyday")
        case "footprint.pauseWhenStill": String(localized: "Pause When Still")
        case "footprint.autoFine": String(localized: "Fine When Moving")
        case "footprint.readWorkouts": String(localized: "Apple Watch Workouts")
        case "footprint.suggestPlaces": String(localized: "Suggest Places")
        case "footprint.simplifyAfter": String(localized: "Simplify Old Tracks")
        case "widget.showAmounts.home": String(localized: "Show Amounts on Home Screen")
        case "widget.showAmounts.lock": String(localized: "Show Amounts on Lock Screen")
        case "liveActivity.showsDuringTrips": String(localized: "Show During Trips")
        case "liveActivity.showsSpend": String(localized: "Show Today's Spend")
        case "liveActivity.departureReminder": String(localized: "Departure Reminder")
        case "liveActivity.reminderMinutes": String(localized: "Remind Before Departure")
        case "liveActivity.liveDistance": String(localized: "Live Distance to Arrival")
        case "weatherReminders.enabled": String(localized: "Weather Reminders")
        case "experiments.watchFootprints": String(localized: "Watch Background Footprints")
        case "backup.automatic": String(localized: "Automatic Backups")
        case "chat.shareLocation": String(localized: "Share Location Automatically")
        case "ledger.name": String(localized: "Ledger Name")
        case "ledger.cover": String(localized: "Cover")
        case "ledger.settlementCurrency": String(localized: "Settlement Currency")
        case "ledger.dates": String(localized: "Dates")
        case "ledger.timeZone": String(localized: "Time Zone")
        case "ledger.shareLocation": String(localized: "Share My Location")
        case "ledger.trackDetail": String(localized: "Track Detail")
        default: id
        }
    }

    // A value as the screen shows it; nil reads as not set.
    static func value(_ id: String, _ raw: String?) -> String {
        guard let raw else { return String(localized: "Not Set") }
        switch raw {
        case "true": return String(localized: "On")
        case "false", "off": return String(localized: "Off")
        default: break
        }
        switch id {
        case "tripView.default": return TripView.defaultTitle(raw)
        case "footprint.tripDefault", "footprint.everyday", "ledger.trackDetail":
            return TrackPrecision(rawValue: raw)?.title ?? String(localized: "Follow Settings")
        case "footprint.simplifyAfter": return TrackHistory(rawValue: raw)?.title ?? raw
        case "liveActivity.reminderMinutes": return Int(raw).map { String(localized: "\($0) min") } ?? raw
        case "ledger.dates":
            let days = raw.components(separatedBy: "..")
            return days.count == 2 ? "\(days[0]) – \(days[1])" : raw
        default: return raw
        }
    }
}
