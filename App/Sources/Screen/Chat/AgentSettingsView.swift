import GRDB
import LedgerPersistence
import SwiftUI
import UIKit

struct AgentSettingsView: View {
    @State private var profile = try? AppServices.store.profile()
    var onOpenProfile: () -> Void
    var onOpenMemory: () -> Void
    var onLogin: () -> Void

    var body: some View {
        Form {
            ProfileCard(profile: profile, onOpen: onOpenProfile, onLogin: onLogin)
            if AISource.current != .local {
                AIAssistantSection(onLogin: onLogin, onShowMemory: onOpenMemory)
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
            Section {
                Button { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) } label: {
                    TileRow(String(localized: "Language"), symbol: "globe", color: .secondary, chevron: true) { Text(Self.language) }
                }
                .accessibilityIdentifier("settings-language")
                TileRow(String(localized: "Version"), symbol: "info.circle", color: .secondary) { Text(Self.version) }
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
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
        super.init(rootView: AgentSettingsView(onOpenProfile: {}, onOpenMemory: {}, onLogin: {}))
        title = String(localized: "Settings")
        rootView = AgentSettingsView { [weak self] in
            self?.navigationController?.pushViewController(ProfileViewController(), animated: true)
        } onOpenMemory: { [weak self] in
            self?.navigationController?.pushViewController(AgentMemoryViewController(), animated: true)
        } onLogin: { [weak self] in
            self?.present(LoginViewController(), animated: true)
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
