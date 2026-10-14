import GRDB
import LedgerPersistence
import StoreKit
import SwiftUI
import UIKit

struct AgentSettingsView: View {
    @State private var profile = try? AppServices.store.profile()
    var onOpenProfile: () -> Void
    var onOpenMemory: () -> Void
    var onOpenUsage: (_ cloud: Bool) -> Void
    var onLogin: () -> Void
    var onOpenStorage: () -> Void
    var onOpenBackup: () -> Void
    var onOpenDeveloper: () -> Void
    var onOpenPrivacy: () -> Void
    var onOpenFootprint: () -> Void
    var onOpenLicenses: () -> Void
    var onOpenDiagnostics: () -> Void = {}
    var onOpenExperiments: () -> Void = {}
    var onOpenWidgets: () -> Void = {}
    @State private var purchase: PaywallPage?
    @State private var managesSubscription = false
    @State private var storageBytes: Int64?
    @State private var ai = AIPreference.shared
    @AppStorage(DeveloperMode.enabledKey) private var developerMode = DeveloperMode.isEnabled
    @AppStorage(TripView.defaultKey) private var tripView = ""

    var body: some View {
        Form {
            ProfileCard(profile: profile, onOpen: onOpenProfile, onLogin: onLogin)
            Section {
                TileRow(String(localized: "AI Features"), symbol: "sparkles", color: .accentColor) {
                    Toggle(String(localized: "AI Features"), isOn: $ai.isEnabled).labelsHidden().accessibilityIdentifier("ai-enabled")
                }
            } footer: {
                Text("Turning this off hides recording with AI, receipt reading and chat. Manual entry isn't affected.")
            }
            .listRowBackground(Color.cardBackground)
            if AISource.current != .local {
                AIAssistantSection(onLogin: onLogin, onShowMemory: onOpenMemory, onShowUsage: onOpenUsage, purchase: $purchase, managesSubscription: $managesSubscription)
            } else {
                Section {
                    Button(action: onOpenMemory) {
                        TileRow(String(localized: "Saved Memories"), symbol: "bookmark", color: .kin, chevron: true)
                    }
                } header: {
                    Text("AI Assistant")
                } footer: {
                    Text("After each chat, local AI picks out clear long-term preferences in the background. You can review and delete them anytime.")
                }
                .listRowBackground(Color.cardBackground)
            }
            Section("General") {
                Button(action: onOpenFootprint) {
                    TileRow(String(localized: "Footprint"), symbol: "point.bottomleft.forward.to.point.topright.scurvepath", color: .kin, chevron: true) {
                        Text(FootprintRecorder.shared.settings.tripDefault.title)
                    }
                }.accessibilityIdentifier("settings-footprint")
                Menu {
                    Picker(selection: $tripView) {
                        Text("Automatic").tag("")
                        ForEach(TripView.allCases) { Text(verbatim: $0.title).tag($0.rawValue) }
                    } label: { EmptyView() }
                } label: {
                    TileRow(String(localized: "Trip Home"), symbol: "suitcase", color: .secondary, chevron: true) { Text(TripView.defaultTitle(tripView)) }
                }
                .tint(.primary)
                .accessibilityIdentifier("settings-trip-view")
                Button(action: onOpenWidgets) {
                    TileRow(String(localized: "Widgets"), symbol: "rectangle.grid.2x2", color: .secondary, chevron: true)
                }
                .accessibilityIdentifier("settings-widgets")
                Button { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } } label: {
                    TileRow(String(localized: "Language"), symbol: "globe", color: .secondary, chevron: true) { Text(Self.language) }
                }
                .accessibilityIdentifier("settings-language")
                Button(action: onOpenExperiments) {
                    TileRow(String(localized: "Experimental Features"), symbol: "testtube.2", color: .secondary, chevron: true)
                }
                .accessibilityIdentifier("settings-experiments")
            }
            .listRowBackground(Color.cardBackground)
            Section("Data & Privacy") {
                Button(action: onOpenPrivacy) {
                    TileRow(String(localized: "Privacy"), symbol: "hand.raised", color: .secondary, chevron: true)
                }.accessibilityIdentifier("settings-privacy")
                Button(action: onOpenStorage) {
                    TileRow(String(localized: "Storage"), symbol: "internaldrive", color: .secondary, chevron: true) {
                        if let storageBytes { Text(storageBytes.byteText).monospacedDigit() }
                    }
                }
                Button(action: onOpenBackup) {
                    TileRow(String(localized: "iCloud Backup"), symbol: "icloud.and.arrow.up", color: .secondary, chevron: true)
                }.accessibilityIdentifier("settings-backup")
            }
            .listRowBackground(Color.cardBackground)
            Section("Help & Support") {
                Button(action: onOpenDiagnostics) {
                    TileRow(String(localized: "Diagnostics"), symbol: "info.circle", color: .secondary, chevron: true)
                }.accessibilityIdentifier("settings-diagnostics")
            }
            .listRowBackground(Color.cardBackground)
            Section("About") {
                TileRow(String(localized: "Version"), symbol: "info.circle", color: .secondary) { Text(Self.version) }
                Button(action: onOpenLicenses) {
                    TileRow(String(localized: "Open Source Licenses"), symbol: "text.alignleft", color: .secondary, chevron: true)
                }
                .accessibilityIdentifier("settings-licenses")
            }
            .listRowBackground(Color.cardBackground)
            if developerMode && DeveloperMode.isEnabled {
                Section {
                    Button(action: onOpenDeveloper) {
                        TileRow(String(localized: "Developer"), symbol: "hammer", color: .secondary, chevron: true)
                    }
                    .accessibilityIdentifier("settings-developer")
                } header: {
                    Text("Developer")
                }
                .listRowBackground(Color.cardBackground)
            }
        }
        .settingsStyle()
        .sheet(item: $purchase) { PaywallSheet(context: .settings($0)) }
        .manageSubscriptionsSheet(isPresented: $managesSubscription)
        .onAppear { Task { storageBytes = await StorageSnapshot.load().total } }
        .task {
            let actorId = AppServices.actorId
            let changes = ValueObservation.tracking { try Profile.fetchOne($0, key: actorId) }.values(in: AppServices.store.writer)
            do { for try await value in changes { profile = value } } catch {}
        }
    }

    private static var language: String {
        let identifier = Bundle.main.preferredLocalizations.first ?? "en"
        return Locale(identifier: identifier).localizedString(forIdentifier: identifier) ?? identifier
    }

    private static let version: String = {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }()
}

final class AgentSettingsViewController: UIHostingController<AgentSettingsView> {
    init() {
        super.init(rootView: AgentSettingsView(onOpenProfile: {}, onOpenMemory: {}, onOpenUsage: { _ in }, onLogin: {}, onOpenStorage: {}, onOpenBackup: {}, onOpenDeveloper: {}, onOpenPrivacy: {}, onOpenFootprint: {}, onOpenLicenses: {}))
        title = String(localized: "Settings")
        rootView = AgentSettingsView { [weak self] in
            self?.navigationController?.pushViewController(ProfileViewController(), animated: true)
        } onOpenMemory: { [weak self] in
            self?.navigationController?.pushViewController(AgentMemoryViewController(), animated: true)
        } onOpenUsage: { [weak self] cloud in
            self?.navigationController?.pushViewController(UsageViewController(showsCloudUsage: cloud), animated: true)
        } onLogin: { [weak self] in
            self?.presentSignIn(style: .full)
        } onOpenStorage: { [weak self] in
            self?.navigationController?.pushViewController(StorageViewController(), animated: true)
        } onOpenBackup: { [weak self] in
            self?.navigationController?.pushViewController(BackupViewController(), animated: true)
        } onOpenDeveloper: { [weak self] in
            self?.navigationController?.pushViewController(DeveloperViewController(), animated: true)
        } onOpenPrivacy: { [weak self] in
            self?.navigationController?.pushViewController(AIPrivacyViewController(), animated: true)
        } onOpenFootprint: { [weak self] in
            self?.navigationController?.pushViewController(FootprintSettingsViewController(), animated: true)
        } onOpenLicenses: { [weak self] in
            self?.navigationController?.pushViewController(LicensesViewController(), animated: true)
        } onOpenDiagnostics: { [weak self] in
            self?.navigationController?.pushViewController(DiagnosticsViewController(), animated: true)
        } onOpenExperiments: { [weak self] in
            self?.navigationController?.pushViewController(ExperimentalFeaturesViewController(), animated: true)
        } onOpenWidgets: { [weak self] in
            self?.navigationController?.pushViewController(WidgetSettingsViewController(), animated: true)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard presentingViewController != nil, navigationController?.viewControllers.first === self else { return }
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }
}
