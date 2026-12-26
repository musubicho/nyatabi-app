import LedgerDomain
import UIKit

// Opens a catalog screen from a chat card: settings screens come up in a sheet over the settings root, ledger screens push from the chat.
@MainActor
enum SettingsRoute {
    static func title(_ screen: SettingsScreen, ledger: Ledger?) -> String {
        switch screen {
        case .settings: String(localized: "Settings")
        case .profile, .account: String(localized: "Profile")
        case .memory: String(localized: "Saved Memories")
        case .usage: String(localized: "Usage")
        case .pro: Brand.pro
        case .footprint: String(localized: "Footprint")
        case .widgets: String(localized: "Widgets")
        case .liveActivities: String(localized: "Live Activities")
        case .weatherReminders: String(localized: "Weather Reminders")
        case .siri: String(localized: "Siri")
        case .language: String(localized: "Language")
        case .experiments: String(localized: "Experimental Features")
        case .privacy: String(localized: "Privacy")
        case .storage: String(localized: "Storage")
        case .backup: String(localized: "iCloud Backup")
        case .diagnostics: String(localized: "Diagnostics")
        case .ledgerSettings: ledger?.isTrip == true ? String(localized: "Trip Settings") : String(localized: "Ledger Settings")
        case .ledgerInvite: String(localized: "Invite")
        case .ledgerStats: String(localized: "Stats")
        case .ledgerExport: String(localized: "Export Excel Spreadsheet")
        }
    }

    static func open(_ screen: SettingsScreen, ledger: Ledger?, from chat: UIViewController) {
        if let controller = settingsPage(screen) {
            let root = AgentSettingsViewController()
            let navigation = UINavigationController(rootViewController: root)
            if let controller { navigation.viewControllers = [root, controller] }
            chat.present(navigation, animated: true)
            return
        }
        switch screen {
        case .language:
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        case .pro:
            chat.present(PaywallViewController(context: .settings(.pro)), animated: true)
        case .ledgerSettings, .ledgerInvite, .ledgerStats, .ledgerExport:
            guard let ledger, let navigation = chat.navigationController else { return }
            switch screen {
            case .ledgerSettings: navigation.pushViewController(LedgerSettingsViewController(ledgerId: ledger.id), animated: true)
            case .ledgerInvite: navigation.pushViewController(InviteViewController(ledger: ledger), animated: true)
            default:
                let page = LedgerViewController(ledger: ledger)
                navigation.pushViewController(page, animated: true)
                page.loadViewIfNeeded()
                if screen == .ledgerStats { page.openStats() } else { page.exportLedger(to: .share) }
            }
        default: break
        }
    }

    // nil for the root itself; .none for screens that are not a settings page.
    private static func settingsPage(_ screen: SettingsScreen) -> UIViewController?? {
        switch screen {
        case .settings: .some(nil)
        case .profile, .account: ProfileViewController()
        case .memory: AgentMemoryViewController()
        case .usage: UsageViewController(showsCloudUsage: AISource.isCloud)
        case .footprint: FootprintSettingsViewController()
        case .widgets: WidgetSettingsViewController()
        case .liveActivities: LiveActivitySettingsViewController()
        case .weatherReminders: WeatherReminderSettingsViewController()
        case .siri: SiriSettingsViewController()
        case .experiments: ExperimentalFeaturesViewController()
        case .privacy: AIPrivacyViewController()
        case .storage: StorageViewController()
        case .backup: BackupViewController()
        case .diagnostics: DiagnosticsViewController()
        case .pro, .language, .ledgerSettings, .ledgerInvite, .ledgerStats, .ledgerExport: .none
        }
    }
}
