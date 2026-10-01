import GRDB
import LedgerPersistence
import SwiftUI
import UIKit

struct AgentSettingsView: View {
    @State private var profile = try? AppServices.store.profile()
    @State private var showsMemory = false
    var onOpenProfile: () -> Void

    var body: some View {
        Form {
            ProfileCard(profile: profile, onOpen: onOpenProfile)
            if AISource.current != .local {
                AIAssistantSection { showsMemory = true }
            } else {
                Section {
                    Button { showsMemory = true } label: {
                        TileRow("已保存的记忆", symbol: "bookmark", color: .kin, chevron: true)
                    }
                } header: {
                    Text("AI 助手")
                } footer: {
                    Text("对话完成后，使用本地 AI 在后台提取明确的长期偏好；你可以随时查看和删除。")
                }
                .listRowBackground(Color.cardBackground)
            }
            Section {
                TileRow("版本", symbol: "info.circle", color: .secondary) { Text(Self.version) }
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
        .task {
            let actorId = AppServices.actorId
            let changes = ValueObservation.tracking { try Profile.fetchOne($0, key: actorId.description) }.values(in: AppServices.store.writer)
            do { for try await value in changes { profile = value } } catch {}
        }
        .sheet(isPresented: $showsMemory) { AgentMemoryView() }
    }

    private static let version: String = {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }()
}

final class AgentSettingsViewController: UIHostingController<AgentSettingsView> {
    init() {
        super.init(rootView: AgentSettingsView(onOpenProfile: {}))
        title = "设置"
        rootView = AgentSettingsView { [weak self] in
            self?.navigationController?.pushViewController(ProfileViewController(), animated: true)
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
