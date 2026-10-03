import SwiftUI
import UIKit

struct LocalAISettingsView: View {
    @State private var settings = AgentSettings.load()
    var onSave: () -> Void
    var onOpenPrivacy: () -> Void = {}

    var body: some View {
        Form {
            Section("Service") {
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
                        Text("Requires an HTTPS URL; HTTP is only allowed for localhost.")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            Section {
                Button("Privacy", action: onOpenPrivacy)
            }
            Section("API Key") {
                SecureField("sk-…", text: $settings.apiKey)
                Text("Stored only in this iPhone's Keychain; never included in ledgers or exports.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", systemImage: "checkmark") {
                    settings.save()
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
        title = String(localized: "Local AI")
        rootView = LocalAISettingsView { [weak self] in self?.navigationController?.popViewController(animated: true) } onOpenPrivacy: { [weak self] in
            self?.navigationController?.pushViewController(AIPrivacyViewController(), animated: true)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
