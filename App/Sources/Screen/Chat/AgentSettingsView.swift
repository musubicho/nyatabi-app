import SwiftUI
import UIKit

struct AgentSettingsView: View {
    @State private var settings = AgentSettings.load()
    @State private var myName = (try? AppServices.store.profile()?.displayName) ?? ""
    @State private var avatar = try? AppServices.store.profile()?.avatar
    @State private var nameError: String?
    @State private var picksAvatar = false
    var onSave: () -> Void

    @State private var showsMemory = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: Spacing.m) {
                    Button { picksAvatar = true } label: {
                        AvatarView(name: myName.isEmpty ? "我" : myName, avatar: avatar, size: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("选择头像")
                    TextField("我的名字", text: $myName)
                }
                if let nameError { Text(nameError).font(.footnote).foregroundStyle(.red) }
            } header: {
                Text("我")
            } footer: {
                Text("新建账本时会用这个名字把你加为成员；已有账本里的名字不会跟着改。头像会同步到你加入的所有账本。")
            }
            AccountSection()
            #if DEBUG
            if AccountModel.shared.isSignedIn { BillingSection() }
            #endif
            Section("服务") {
                Picker("Provider", selection: $settings.provider) {
                    ForEach(AgentProviderKind.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: settings.provider) { _, provider in
                    settings.model = UserDefaults.standard.string(forKey: "agent.model.\(provider.rawValue)") ?? provider.defaultModel
                    settings.apiKey = Keychain.read(account: provider.rawValue) ?? ""
                    settings.readsImages = AgentSettings.readsImages(provider)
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
            Section {
                Toggle("模型可以读图片", isOn: $settings.readsImages)
            } footer: {
                Text("扫描小票需要能读图片的模型，如 Claude、GPT-4o。DeepSeek 对话模型不支持。")
            }
            Section {
                Button("查看已保存的记忆") { showsMemory = true }
            } footer: {
                Text("对话完成后，使用当前 AI 服务在后台提取明确的长期偏好；你可以随时查看和删除。")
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
                Button("保存", systemImage: "checkmark", action: save)
                    .disabled(settings.model.isEmpty)
            }
        }
        .sheet(isPresented: $showsMemory) { AgentMemoryView() }
        .sheet(isPresented: $picksAvatar) {
            AvatarPicker(name: myName.isEmpty ? "我" : myName, selection: avatar, onPick: pickAvatar)
        }
    }

    private func pickAvatar(_ key: String?) {
        do {
            if !myName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { try AppServices.store.setProfileName(myName) }
            try AppServices.store.setProfileAvatar(key)
            avatar = key
            nameError = nil
        } catch {
            nameError = error.localizedDescription
        }
    }

    private func save() {
        if !myName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            do { try AppServices.store.setProfileName(myName) } catch {
                nameError = error.localizedDescription
                return
            }
        }
        settings.save()
        AgentMemoryExtractor.shared.start()
        onSave()
    }
}

final class AgentSettingsViewController: UIHostingController<AgentSettingsView> {
    init() {
        super.init(rootView: AgentSettingsView(onSave: {}))
        title = "AI 设置"
        rootView = AgentSettingsView { [weak self] in self?.navigationController?.popViewController(animated: true) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
