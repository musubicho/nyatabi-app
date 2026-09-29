#if DEBUG
import SwiftUI
import UIKit

struct LocalAISettingsView: View {
    @State private var settings = AgentSettings.load()
    var onSave: () -> Void

    var body: some View {
        Form {
            Section("服务") {
                Picker("Provider", selection: $settings.provider) {
                    ForEach(AgentProviderKind.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: settings.provider) { _, provider in
                    settings.model = UserDefaults.standard.string(forKey: "agent.model.\(provider.rawValue)") ?? provider.defaultModel
                    settings.apiKey = Keychain.read(account: provider.rawValue) ?? ""
                }
                TextField("Model", text: $settings.model)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if settings.provider == .openai {
                    TextField("Base URL", text: $settings.baseURL)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if !settings.baseURL.isEmpty, !AgentSettings.isAllowedBaseURL(settings.baseURL) {
                        Text("需要 HTTPS 地址；HTTP 仅允许 localhost。")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            Section("API Key") {
                SecureField("sk-…", text: $settings.apiKey)
                Text("仅保存在本机 Keychain，不会进入账本或导出文件。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", systemImage: "checkmark") {
                    settings.save()
                    AgentMemoryExtractor.shared.start()
                    onSave()
                }
                .disabled(settings.model.isEmpty)
            }
        }
    }
}

final class LocalAISettingsViewController: UIHostingController<LocalAISettingsView> {
    init() {
        super.init(rootView: LocalAISettingsView(onSave: {}))
        title = "本地 AI"
        rootView = LocalAISettingsView { [weak self] in self?.navigationController?.popViewController(animated: true) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
#endif
