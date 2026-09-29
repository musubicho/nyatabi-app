import SwiftUI
import UIKit

struct AgentSettingsView: View {
    @State private var myName = (try? AppServices.store.profile()?.displayName) ?? ""
    @State private var avatar = try? AppServices.store.profile()?.avatar
    @State private var nameError: String?
    @State private var picksAvatar = false
    @State private var account = AccountModel.shared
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
            if AISource.isCloud {
                if account.isSignedIn {
                    BillingSection { showsMemory = true }
                } else {
                    Section("AI 助手") {
                        Text("登录后使用 AI 助手，手动记账不受影响。").foregroundStyle(.secondary)
                    }
                }
            } else {
                Section {
                    Button("查看已保存的记忆") { showsMemory = true }
                } header: {
                    Text("AI 助手")
                } footer: {
                    Text("对话完成后，使用本地 AI 在后台提取明确的长期偏好；你可以随时查看和删除。")
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", systemImage: "checkmark", action: save)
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
        onSave()
    }
}

final class AgentSettingsViewController: UIHostingController<AgentSettingsView> {
    init() {
        super.init(rootView: AgentSettingsView(onSave: {}))
        title = "应用设置"
        rootView = AgentSettingsView { [weak self] in self?.navigationController?.popViewController(animated: true) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
