import CoreLocation
import CoreMotion
import Foundation
import LedgerDomain
import LedgerPersistence
import UIKit
import WidgetKit

// A propose_settings_change card: the settings the assistant suggested, applied all together when the user taps Apply.
@MainActor
struct SettingsChange: Equatable {
    struct Item: Equatable, Decodable {
        let id: String
        let value: String

        init(id: String, value: String) {
            self.id = id
            self.value = value
        }

        // The card keeps the model's own arguments: read them as the assistant's check did, trimmed, true and 30 as text.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            let raw = if let flag = try? container.decode(Bool.self, forKey: .value) { flag ? "true" : "false" }
                else if let number = try? container.decode(Int.self, forKey: .value) { String(number) }
                else { try container.decode(String.self, forKey: .value) }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            value = id == "ledger.settlementCurrency" ? trimmed.uppercased() : trimmed
        }

        private enum CodingKeys: String, CodingKey { case id, value }
    }

    let items: [Item]

    static func decode(_ payload: String) throws -> SettingsChange {
        struct Payload: Decodable { let changes: [Item] }
        let changes = try JSONDecoder().decode(Payload.self, from: Data(payload.utf8)).changes
        guard !changes.isEmpty, changes.allSatisfy({ SettingsWriter.writers[$0.id] != nil }) else { throw SettingsChangeError.malformed }
        return SettingsChange(items: changes)
    }

    var needsPro: Bool { items.contains { SettingsWriter.needsPro($0.id, $0.value) } }

    // Checks every item, so a value the app would refuse fails before anything is written. Then writes them in order; when one
    // still fails (a relay call, a permission), the ones already written get their old value back, then the error is thrown.
    static func apply(_ items: [Item], check: (String, String) throws -> Void = { _, _ in }, read: (String) throws -> String?,
                      write: (String, String) async throws -> Void) async throws {
        for item in items { try check(item.id, item.value) }
        var written: [(id: String, old: String?)] = []
        do {
            for item in items {
                let old = try read(item.id)
                try await write(item.id, item.value)
                written.append((item.id, old))
                guard try read(item.id) == item.value else { throw SettingsChangeError.notApplied(item.id) }
            }
        } catch {
            for (id, old) in written.reversed() {
                if let old { try? await write(id, old) }
            }
            throw error
        }
    }
}

enum SettingsChangeError: Error, Equatable, LocalizedError {
    case malformed
    case invalid(String)
    case notOwner
    case notTrip
    case notApplied(String)

    var errorDescription: String? {
        switch self {
        case .malformed: String(localized: "This card can't be read.")
        case .invalid(let id): String(localized: "\(SettingsLabels.title(id)) can't take that value.")
        case .notOwner: String(localized: "Only the ledger's owner can change this.")
        case .notTrip: String(localized: "This setting is only for trips.")
        case .notApplied(let id): String(localized: "\(SettingsLabels.title(id)) couldn't be changed. Try it in Settings.")
        }
    }
}

// How the app writes each setting the assistant may change: the same calls its settings screens make, side effects included.
// Settings the user changes only on their screen (sign-in, AI on and off, cloud sync, ledger lock) have no writer.
@MainActor
enum SettingsWriter {
    struct Context {
        let ledgerId: EntityID?
        let store: LedgerStore
        // Shows the permission prompt a setting needs, as its screen would.
        weak var presenter: UIViewController?
    }

    typealias Write = @MainActor (_ value: String, _ context: Context) async throws -> Void

    // Pro-only settings need Pro to turn on; turning them off stays free.
    static let proToTurnOn: Set<String> = ["groupSuggestions.enabled", "footprint.autoFine", "footprint.readWorkouts", "weatherReminders.enabled", "backup.automatic"]
    static let proValues: [String: Set<String>] = [
        "footprint.tripDefault": ["fine"], "footprint.everyday": ["saver", "fine"], "ledger.trackDetail": ["saver", "fine"],
    ]

    static func needsPro(_ id: String, _ value: String) -> Bool {
        (proToTurnOn.contains(id) && value == "true") || proValues[id]?.contains(value) == true
    }

    static let writers: [String: Write] = global.merging(ledger) { first, _ in first }

    private static let global: [String: Write] = [
        "profile.displayName": { value, context in try context.store.setProfileName(value) },
        "lobehub.model": { value, _ in
            guard AISource.current == .lobehub, let model = LobeHubAccount.shared.models.first(where: { $0.id == value }) else {
                throw SettingsChangeError.invalid("lobehub.model")
            }
            LobeHubAccount.shared.select(model)
        },
        "groupSuggestions.enabled": { value, _ in try await GroupAgentSync.shared.setSuggestions(try bool(value, "groupSuggestions.enabled")) },
        "tripView.default": { value, _ in
            guard value == "automatic" || TripView(rawValue: value) != nil else { throw SettingsChangeError.invalid("tripView.default") }
            if value == "automatic" { UserDefaults.standard.removeObject(forKey: TripView.defaultKey) } else { UserDefaults.standard.set(value, forKey: TripView.defaultKey) }
        },
        "footprint.tripDefault": { value, _ in FootprintRecorder.shared.settings.tripDefault = try precision(value, "footprint.tripDefault") },
        "footprint.everyday": { value, context in
            let recorder = FootprintRecorder.shared
            let precision = value == "off" ? nil : try precision(value, "footprint.everyday")
            let turningOn = recorder.settings.everyday == nil && precision != nil
            recorder.settings.everyday = precision
            if turningOn, recorder.authorization != .authorizedAlways, let presenter = context.presenter { FootprintIntro.present(for: nil, from: presenter) }
        },
        "footprint.pauseWhenStill": { value, _ in FootprintRecorder.shared.settings.pauseWhenStill = try bool(value, "footprint.pauseWhenStill") },
        "footprint.autoFine": { value, _ in
            let on = try bool(value, "footprint.autoFine")
            FootprintRecorder.shared.settings.autoFine = on
            if on, CMMotionActivityManager.authorizationStatus() == .notDetermined {
                CMMotionActivityManager().queryActivityStarting(from: Date().addingTimeInterval(-60), to: Date(), to: .main) { _, _ in }
            }
        },
        "footprint.readWorkouts": { value, _ in await WorkoutRouteImporter.shared.setEnabled(try bool(value, "footprint.readWorkouts")) },
        "footprint.suggestPlaces": { value, _ in FootprintRecorder.shared.settings.suggestPlaces = try bool(value, "footprint.suggestPlaces") },
        "footprint.simplifyAfter": { value, _ in
            guard let history = TrackHistory(rawValue: value) else { throw SettingsChangeError.invalid("footprint.simplifyAfter") }
            FootprintRecorder.shared.settings.simplifyAfter = history
        },
        "widget.showAmounts.home": { value, _ in
            WidgetStore.showsHomeAmounts = try bool(value, "widget.showAmounts.home")
            WidgetCenter.shared.reloadAllTimelines()
        },
        "widget.showAmounts.lock": { value, _ in
            WidgetStore.showsLockAmounts = try bool(value, "widget.showAmounts.lock")
            WidgetCenter.shared.reloadAllTimelines()
            NotificationCenter.default.post(name: TripActivitySettings.changed, object: nil)
        },
        "liveActivity.showsDuringTrips": { value, _ in TripActivitySettings.showsDuringTrips = try bool(value, "liveActivity.showsDuringTrips") },
        "liveActivity.showsSpend": { value, _ in TripActivitySettings.showsSpend = try bool(value, "liveActivity.showsSpend") },
        "liveActivity.departureReminder": { value, _ in TripActivitySettings.departureReminder = try bool(value, "liveActivity.departureReminder") },
        "liveActivity.reminderMinutes": { value, _ in
            guard let minutes = Int(value), TripActivitySettings.reminderChoices.contains(minutes) else { throw SettingsChangeError.invalid("liveActivity.reminderMinutes") }
            TripActivitySettings.reminderMinutes = minutes
        },
        "liveActivity.liveDistance": { value, _ in
            let on = try bool(value, "liveActivity.liveDistance")
            TripActivitySettings.liveDistance = on
            let status = CLLocationManager().authorizationStatus
            if on, status != .authorizedAlways, status != .authorizedWhenInUse { FootprintRecorder.shared.requestPermission() }
        },
        "weatherReminders.enabled": { value, _ in try await WeatherReminders.shared.set(try bool(value, "weatherReminders.enabled")) },
        "experiments.watchFootprints": { value, _ in ExperimentalFeatures.shared.watchFootprints = try bool(value, "experiments.watchFootprints") },
        // Turning it on asks iCloud and Pro; when either says no the value stays off, and the check after writing reports it.
        "backup.automatic": { value, _ in BackupModel.shared.setAutomatic(try bool(value, "backup.automatic")) },
        "chat.shareLocation": { value, _ in ChatLocationProvider.shared.isEnabled = try bool(value, "chat.shareLocation") },
    ]

    private static let ledger: [String: Write] = [
        "ledger.name": { value, context in try context.store.setLedgerName(id: try ledgerId(context), name: value) },
        "ledger.cover": { value, context in
            guard LedgerCovers.all.contains(value) else { throw SettingsChangeError.invalid("ledger.cover") }
            try context.store.setLedgerCover(id: try ledgerId(context), cover: value)
        },
        "ledger.settlementCurrency": { value, context in
            let id = try owned(context)
            guard value.count == 3, value.allSatisfy(\.isUppercase) else { throw SettingsChangeError.invalid("ledger.settlementCurrency") }
            try context.store.setSettlementCurrency(ledgerId: id, currency: value)
        },
        "ledger.dates": { value, context in
            let id = try owned(context)
            let days = value.components(separatedBy: "..")
            guard days.count == 2 else { throw SettingsChangeError.invalid("ledger.dates") }
            try context.store.setLedgerDates(id: id, startsOn: days[0], endsOn: days[1])
        },
        "ledger.timeZone": { value, context in try context.store.setLedgerTimeZone(id: try owned(context), timeZone: value) },
        "ledger.shareLocation": { value, context in CompanionLocations.shared.setSharing(try bool(value, "ledger.shareLocation"), ledgerId: try trip(context)) },
        "ledger.trackDetail": { value, context in
            let id = try trip(context)
            FootprintRecorder.shared.settings.trips[id] = value == "follow" ? nil : try precision(value, "ledger.trackDetail")
        },
    ]

    private static let bools: Set<String> = [
        "groupSuggestions.enabled", "footprint.pauseWhenStill", "footprint.autoFine", "footprint.readWorkouts", "footprint.suggestPlaces",
        "widget.showAmounts.home", "widget.showAmounts.lock", "liveActivity.showsDuringTrips", "liveActivity.showsSpend", "liveActivity.departureReminder",
        "liveActivity.liveDistance", "weatherReminders.enabled", "experiments.watchFootprints", "backup.automatic", "chat.shareLocation",
    ]

    // What the writer would refuse, found before any item is written: values, the chat's ledger, owner and trip-only settings.
    static func check(_ id: String, _ value: String, _ context: Context) throws {
        if bools.contains(id) { _ = try bool(value, id); return }
        switch id {
        case "lobehub.model":
            guard AISource.current == .lobehub, LobeHubAccount.shared.models.contains(where: { $0.id == value }) else { throw SettingsChangeError.invalid(id) }
        case "tripView.default":
            guard value == "automatic" || TripView(rawValue: value) != nil else { throw SettingsChangeError.invalid(id) }
        case "footprint.tripDefault": _ = try precision(value, id)
        case "footprint.everyday": if value != "off" { _ = try precision(value, id) }
        case "footprint.simplifyAfter": guard TrackHistory(rawValue: value) != nil else { throw SettingsChangeError.invalid(id) }
        case "liveActivity.reminderMinutes":
            guard let minutes = Int(value), TripActivitySettings.reminderChoices.contains(minutes) else { throw SettingsChangeError.invalid(id) }
        case "profile.displayName": guard !value.isEmpty else { throw SettingsChangeError.invalid(id) }
        case "ledger.name": _ = try ledgerId(context); guard !value.isEmpty else { throw SettingsChangeError.invalid(id) }
        case "ledger.cover": _ = try ledgerId(context); guard LedgerCovers.all.contains(value) else { throw SettingsChangeError.invalid(id) }
        case "ledger.settlementCurrency":
            _ = try owned(context)
            guard value.count == 3, value.allSatisfy({ $0.isASCII && $0.isUppercase }) else { throw SettingsChangeError.invalid(id) }
        case "ledger.dates":
            _ = try owned(context)
            let days = value.components(separatedBy: "..")
            guard days.count == 2, let start = day(days[0]), let end = day(days[1]), start <= end else { throw SettingsChangeError.invalid(id) }
        case "ledger.timeZone":
            _ = try owned(context)
            guard TimeZone(identifier: value) != nil else { throw SettingsChangeError.invalid(id) }
        case "ledger.shareLocation": _ = try bool(value, id); _ = try trip(context)
        case "ledger.trackDetail": _ = try trip(context); if value != "follow" { _ = try precision(value, id) }
        default: throw SettingsChangeError.malformed
        }
    }

    private static func day(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text).flatMap { formatter.string(from: $0) == text ? $0 : nil }
    }

    // The value as <settings> shows it, read back after writing to check it took.
    static func read(_ id: String, _ context: Context) throws -> String? {
        let value: SettingsRegistry.Value
        if let read = SettingsRegistry.global[id] {
            value = read()
        } else {
            let ledger = try context.ledgerId.flatMap { try context.store.harnessLedger(id: $0.description) }
            value = SettingsRegistry.stored[id]?(ledger, try context.store.harnessProfile())
        }
        return switch value {
        case let flag as Bool: flag ? "true" : "false"
        case let number as Int: String(number)
        case let text as String: text
        default: nil
        }
    }

    private static func bool(_ value: String, _ id: String) throws -> Bool {
        switch value {
        case "true": true
        case "false": false
        default: throw SettingsChangeError.invalid(id)
        }
    }

    private static func precision(_ value: String, _ id: String) throws -> TrackPrecision {
        guard let precision = TrackPrecision(rawValue: value) else { throw SettingsChangeError.invalid(id) }
        return precision
    }

    private static func ledgerId(_ context: Context) throws -> EntityID {
        guard let id = context.ledgerId else { throw SettingsChangeError.malformed }
        return id
    }

    private static func owned(_ context: Context) throws -> EntityID {
        let id = try ledgerId(context)
        guard try context.store.isOwner(ledgerId: id) else { throw SettingsChangeError.notOwner }
        return id
    }

    private static func trip(_ context: Context) throws -> EntityID {
        let id = try ledgerId(context)
        guard try context.store.harnessLedger(id: id.description)?["startsOn"] is String else { throw SettingsChangeError.notTrip }
        return id
    }
}
