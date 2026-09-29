import SwiftUI
import UIKit

struct ProfileView: View {
    @State private var name = (try? AppServices.store.profile()?.displayName) ?? ""
    @State private var avatar = try? AppServices.store.profile()?.avatar
    @State private var nameError: String?
    @State private var picksAvatar = false
    @FocusState private var editsName: Bool

    var body: some View {
        Form {
            Section {
                Button { picksAvatar = true } label: {
                    VStack(spacing: Spacing.s) {
                        AvatarBadge(name: displayName, avatar: avatar, size: 96)
                        Text("更换头像").font(.subheadline.weight(.medium)).foregroundStyle(Color.accentColor)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("更换头像")
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: Spacing.s, trailing: 0))
            Section {
                LabeledContent("名字") {
                    TextField("我的名字", text: $name)
                        .multilineTextAlignment(.trailing)
                        .focused($editsName)
                        .submitLabel(.done)
                        .onSubmit(saveName)
                }
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let nameError { Text(nameError).foregroundStyle(.red) }
                    Text("新建账本时用这个名字把你加为成员；已有账本里的名字不会跟着改。头像会同步到你加入的所有账本。")
                }
            }
            .listRowBackground(Color.cardBackground)
            AccountSections()
        }
        .settingsStyle()
        .onChange(of: editsName) { _, editing in if !editing { saveName() } }
        .onDisappear(perform: saveName)
        .sheet(isPresented: $picksAvatar) {
            AvatarPicker(name: displayName, selection: avatar, onPick: pickAvatar)
        }
    }

    private var displayName: String { name.isEmpty ? "我" : name }

    private func saveName() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name != (try? AppServices.store.profile()?.displayName) else { return }
        do {
            try AppServices.store.setProfileName(name)
            nameError = nil
        } catch {
            nameError = error.localizedDescription
        }
    }

    private func pickAvatar(_ key: String?) {
        do {
            saveName()
            try AppServices.store.setProfileAvatar(key)
            avatar = key
        } catch {
            nameError = error.localizedDescription
        }
    }
}

final class ProfileViewController: UIHostingController<ProfileView> {
    init() {
        super.init(rootView: ProfileView())
        title = "个人资料"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
