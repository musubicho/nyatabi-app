import Foundation
import LedgerDomain
import LedgerPersistence

// The screens the assistant can open, by their id in Packages/Harness/src/app/catalog.json.
enum SettingsScreen: String, CaseIterable {
    case settings
    case profile = "settings.profile"
    case memory = "settings.memory"
    case usage = "settings.usage"
    case pro = "settings.pro"
    case footprint = "settings.footprint"
    case widgets = "settings.widgets"
    case liveActivities = "settings.liveActivities"
    case weatherReminders = "settings.weatherReminders"
    case siri = "settings.siri"
    case language = "settings.language"
    case experiments = "settings.experiments"
    case privacy = "settings.privacy"
    case storage = "settings.storage"
    case backup = "settings.backup"
    case diagnostics = "settings.diagnostics"
    case account = "settings.account"
    case ledgerSettings = "ledger.settings"
    case ledgerInvite = "ledger.invite"
    case ledgerStats = "ledger.stats"
    case ledgerExport = "ledger.export"
}

// Current values of every setting in the catalog, as the assistant sees them in <settings>.
// SettingsRegistryTests keeps these ids equal to the catalog's, so a setting added to one is added to the other.
@MainActor
enum SettingsRegistry {
    typealias Value = (any Sendable)?

    static let global: [String: () -> Value] = [
        "ai.enabled": { AIPreference.shared.isEnabled },
        "ai.source": { AISource.current.rawValue },
        "lobehub.model": { LobeHub.storedModel?.id },
        "groupSuggestions.enabled": { GroupAgentSync.shared.suggestions },
        "tripView.default": { UserDefaults.standard.string(forKey: TripView.defaultKey).flatMap(TripView.init(rawValue:))?.rawValue ?? "automatic" },
        "footprint.tripDefault": { FootprintRecorder.shared.settings.tripDefault.rawValue },
        "footprint.everyday": { FootprintRecorder.shared.settings.everyday?.rawValue ?? "off" },
        "footprint.pauseWhenStill": { FootprintRecorder.shared.settings.pauseWhenStill },
        "footprint.autoFine": { FootprintRecorder.shared.settings.autoFine },
        "footprint.readWorkouts": { FootprintRecorder.shared.settings.readWorkouts },
        "footprint.suggestPlaces": { FootprintRecorder.shared.settings.suggestPlaces },
        "footprint.simplifyAfter": { FootprintRecorder.shared.settings.simplifyAfter.rawValue },
        "widget.showAmounts.home": { WidgetStore.showsHomeAmounts },
        "widget.showAmounts.lock": { WidgetStore.showsLockAmounts },
        "liveActivity.showsDuringTrips": { TripActivitySettings.showsDuringTrips },
        "liveActivity.showsSpend": { TripActivitySettings.showsSpend },
        "liveActivity.departureReminder": { TripActivitySettings.departureReminder },
        "liveActivity.reminderMinutes": { TripActivitySettings.reminderMinutes },
        "liveActivity.liveDistance": { TripActivitySettings.liveDistance },
        "weatherReminders.enabled": { WeatherReminders.shared.enabled },
        "experiments.watchFootprints": { ExperimentalFeatures.shared.watchFootprints },
        "backup.automatic": { BackupModel.shared.automatic },
        "chat.shareLocation": { ChatLocationProvider.shared.isEnabled },
        "account.cloudSync": { AccountModel.shared.cloudSync },
        "account.signedIn": { AccountModel.shared.isSignedIn },
        "pro.active": { BillingModel.shared.isPro },
    ]

    // Settings that live in the store or belong to one ledger, read with the ledger's row.
    static let stored: [String: (_ ledger: [String: Any]?, _ profile: [String: Any]?) -> Value] = [
        "profile.displayName": { _, profile in profile?["displayName"] as? String },
        "ledger.name": { ledger, _ in ledger?["name"] as? String },
        "ledger.cover": { ledger, _ in ledger?["type"] as? String },
        "ledger.settlementCurrency": { ledger, _ in ledger?["settlementCurrency"] as? String },
        "ledger.dates": { ledger, _ in
            guard let start = ledger?["startsOn"] as? String, let end = ledger?["endsOn"] as? String else { return nil }
            return "\(start)..\(end)"
        },
        "ledger.timeZone": { ledger, _ in ledger?["timeZone"] as? String },
        "ledger.shareLocation": { ledger, _ in (ledger?["id"] as? String).map(CompanionShare.isSharing) },
        "ledger.trackDetail": { ledger, _ in
            guard let id = (ledger?["id"] as? String).flatMap(EntityID.init) else { return nil }
            return FootprintRecorder.shared.settings.trips[id]?.rawValue ?? "follow"
        },
        "ledger.locked": { ledger, _ in (ledger?["id"] as? String).map(LedgerLockPreferences.ids.contains) },
    ]

    static var ids: Set<String> { Set(global.keys).union(stored.keys) }

    // JSON for the harness: every global value, plus that ledger's when ledgerId is set. A missing value is null.
    static func snapshot(ledgerId: String?, store: LedgerStore) throws -> Data {
        let ledger = try ledgerId.flatMap { try store.harnessLedger(id: $0) }
        let profile = try store.harnessProfile()
        var values: [String: Any] = [:]
        for (id, read) in global { values[id] = read() ?? NSNull() }
        for (id, read) in stored where ledger != nil || !id.hasPrefix("ledger.") { values[id] = read(ledger, profile) ?? NSNull() }
        return try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])
    }
}
