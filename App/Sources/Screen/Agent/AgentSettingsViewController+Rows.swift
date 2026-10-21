import LedgerPersistence
import UIKit

extension AgentSettingsViewController {
    func makeSnapshot() -> NSDiffableDataSourceSnapshot<Section, Item> {
        rows = [:]
        headers = [:]
        footers = [:]
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        addProfile(to: &snapshot)
        if AppServices.relay.compatibility.requiresUpgrade {
            append(.serverUpgrade, rows: [(.serverUpgrade, Row(title: String(localized: "Update Nyatabi"),
                subtitle: String(localized: "Online features are paused until you update. Your local data is kept."), identifier: "settings-server-update", isError: true))], to: &snapshot)
        }
        addAssistant(to: &snapshot)
        if !DeveloperMode.isSandbox {
            let footer = GroupSuggestionsSetting.footer(enabled: AIPreference.shared.isEnabled, source: AISource.current, signedIn: account.isSignedIn)
            append(.group, rows: [(.groupSuggestions, Row(title: String(localized: "Show Musubi suggestions in group chats"), symbol: "sparkles", disclosure: false))],
                   footer: footer, to: &snapshot)
        }
        addGeneral(to: &snapshot)
        append(.privacy, rows: [
            (.privacy, Row(title: String(localized: "Privacy"), symbol: "hand.raised", identifier: "settings-privacy")),
            (.storage, Row(title: String(localized: "Storage"), symbol: "internaldrive", value: storageBytes?.byteText)),
            (.backup, Row(title: String(localized: "iCloud Backup"), symbol: "icloud.and.arrow.up", identifier: "settings-backup")),
        ] + dataUpdatesRow, header: String(localized: "Data & Privacy"), to: &snapshot)
        append(.help, rows: [(.diagnostics, Row(title: String(localized: "Diagnostics"), symbol: "info.circle", identifier: "settings-diagnostics"))],
               header: String(localized: "Help & Support"), to: &snapshot)
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
        append(.about, rows: [
            (.version, Row(title: String(localized: "Version"), symbol: "info.circle", value: version, disclosure: false)),
            (.licenses, Row(title: String(localized: "Open Source Licenses"), symbol: "text.alignleft", identifier: "settings-licenses")),
        ], header: String(localized: "About"), to: &snapshot)
        if DeveloperMode.isEnabled {
            append(.developer, rows: [(.developer, Row(title: String(localized: "Developer"), symbol: "hammer", identifier: "settings-developer"))],
                   header: String(localized: "Developer"), to: &snapshot)
        }
        return snapshot
    }

    private var weatherRemindersValue: String {
        guard BillingModel.shared.isPro else { return Brand.pro }
        return WeatherReminders.shared.enabled ? String(localized: "On") : String(localized: "Off")
    }

    private var dataUpdatesRow: [(Item, Row)] {
        guard let value = DataUpdateText.summary(AppMigrationCoordinator.shared.states) else { return [] }
        return [(.dataUpdates, Row(title: String(localized: "Data Updates"), symbol: "arrow.triangle.2.circlepath", value: value, identifier: "settings-data-updates"))]
    }

    func append(_ section: Section, rows additions: [(Item, Row)], header: String? = nil, footer: String? = nil,
                to snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>) {
        snapshot.appendSections([section])
        snapshot.appendItems(additions.map(\.0), toSection: section)
        for (item, row) in additions { rows[item] = row }
        headers[section] = header
        footers[section] = footer
    }

    private func addProfile(to snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>) {
        hero = makeHero()
        var notes = [account.message].compactMap(\.self)
        if !billing.refreshFailed, AISource.current != .local, let message = billing.message { notes.append(message) }
        if hero.showsSignIn {
            notes.append(String(localized: "After you sign in, ledgers on this iPhone are uploaded to your account. Sign in on a new phone to restore them."))
        }
        append(.profile, rows: [(.profile, Row(title: hero.name, disclosure: false))], footer: notes.isEmpty ? nil : notes.joined(separator: "\n"), to: &snapshot)
    }

    private func addGeneral(to snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>) {
        let selected = UserDefaults.standard.string(forKey: TripView.defaultKey) ?? ""
        let options = [("", String(localized: "Automatic"))] + TripView.allCases.map { ($0.rawValue, $0.title) }
        let menu = UIMenu(children: options.map { value, title in
            UIAction(title: title, state: selected == value ? .on : .off) { [weak self] _ in
                UserDefaults.standard.set(value, forKey: TripView.defaultKey)
                self?.setNeedsUpdateProperties()
            }
        })
        let identifier = Bundle.main.preferredLocalizations.first ?? "en"
        append(.general, rows: [
            (.footprint, Row(title: String(localized: "Footprint"), symbol: "point.bottomleft.forward.to.point.topright.scurvepath",
                            value: FootprintRecorder.shared.settings.shownTripDefault(pro: BillingModel.shared.isPro).title, identifier: "settings-footprint")),
            (.tripView, Row(title: String(localized: "Trip Home"), symbol: "suitcase", value: TripView.defaultTitle(selected), identifier: "settings-trip-view", menu: menu)),
            (.widgets, Row(title: String(localized: "Widgets"), symbol: "rectangle.grid.2x2", identifier: "settings-widgets")),
            (.liveActivities, Row(title: String(localized: "Live Activities"), symbol: "platter.filled.top.iphone", identifier: "settings-live-activities")),
            (.weatherReminders, Row(title: String(localized: "Weather Reminders"), symbol: "cloud.rain", value: weatherRemindersValue, identifier: "settings-weather-reminders")),
            (.siri, Row(title: String(localized: "Siri"), symbol: "siri", identifier: "settings-siri")),
            (.language, Row(title: String(localized: "Language"), symbol: "globe", value: Locale(identifier: identifier).localizedString(forIdentifier: identifier) ?? identifier,
                           identifier: "settings-language")),
            (.experiments, Row(title: String(localized: "Experimental Features"), symbol: "testtube.2", identifier: "settings-experiments")),
        ], header: String(localized: "General"), to: &snapshot)
    }

    func open(_ item: Item) {
        let needsServer = [.login, .memory, .retry].contains(item) || (item == .usage && showsCloudUsage) || (item == .heroCloud && AISource.isCloud)
        if needsServer, !ServerUpgradeNotice.requireServerFeatures() { return }
        let controller: UIViewController?
        switch item {
        case .profile: controller = ProfileViewController()
        case .memory: controller = AgentMemoryViewController()
        case .usage: controller = UsageViewController(showsCloudUsage: showsCloudUsage)
        case .footprint: controller = FootprintSettingsViewController()
        case .widgets: controller = WidgetSettingsViewController()
        case .liveActivities: controller = LiveActivitySettingsViewController()
        case .weatherReminders: controller = WeatherReminderSettingsViewController()
        case .siri: controller = SiriSettingsViewController()
        case .experiments: controller = ExperimentalFeaturesViewController()
        case .privacy: controller = AIPrivacyViewController()
        case .storage: controller = StorageViewController()
        case .backup: controller = BackupViewController()
        case .dataUpdates: controller = DataUpdatesViewController()
        case .diagnostics: controller = DiagnosticsViewController()
        case .licenses: controller = LicensesViewController()
        case .developer: controller = DeveloperViewController()
        default: controller = nil
        }
        if let controller { push(controller, for: item); return }
        switch item {
        case .serverUpgrade: ServerUpgradeNotice.openStore()
        case .login: presentSignIn(style: .full)
        case .heroCloud: openHeroCloud()
        case .reconnect: account.signInWithLobeHub()
        case .pro: openPro()
        case .retry: Task { await billing.refresh() }
        case .language:
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        default: break
        }
    }
}
