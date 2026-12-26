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
            case .ledgerStats: navigation.pushViewController(LedgerStatsViewController(ledgerId: ledger.id), animated: true)
            default: export(ledger, in: navigation)
            }
        default: break
        }
    }

    // Export runs on the ledger page (it holds the Pro check and the export controller): back to that page when the chat came from it,
    // otherwise onto a new one, starting once the push has finished.
    private static func export(_ ledger: Ledger, in navigation: UINavigationController) {
        if let page = navigation.viewControllers.last(where: { ($0 as? LedgerViewController)?.ledger.id == ledger.id }) as? LedgerViewController {
            navigation.popToViewController(page, animated: true)
            page.exportLedger(to: .share)
            return
        }
        let page = LedgerViewController(ledger: ledger)
        CATransaction.begin()
        CATransaction.setCompletionBlock { page.exportLedger(to: .share) }
        navigation.pushViewController(page, animated: true)
        CATransaction.commit()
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
