import LedgerPersistence
import SwiftUI
import UIKit

struct ProfileView: View {
    @State private var name = (try? AppServices.store.profile()?.displayName) ?? ""
    @State private var avatar = try? AppServices.store.profile()?.avatar
    @State private var nameError: String?
    @State private var picksAvatar = false
    @State private var showsLogin = false
    @State private var showsEmailDeletion = false
    @FocusState private var editsName: Bool

    var body: some View {
        Form {
            Section {
                Button { picksAvatar = true } label: {
                    VStack(spacing: Spacing.s) {
                        AvatarBadge(name: displayName, avatar: avatar, size: 96)
                        Text("Change Avatar").font(.subheadline.weight(.medium)).foregroundStyle(Color.accentColor)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Change Avatar")
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: Spacing.s, trailing: 0))
            Section {
                LabeledContent("Name") {
                    TextField("My name", text: $name)
                        .multilineTextAlignment(.trailing)
                        .focused($editsName)
                        .submitLabel(.done)
                        .onSubmit(saveName)
                }
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let nameError { Text(nameError).foregroundStyle(.red) }
                    Text("New trips and ledgers add you as a member with this name; ones you've already joined keep the old name. Your avatar updates everywhere.")
                }
            }
            .listRowBackground(Color.cardBackground)
            AccountSections(onLogin: { showsLogin = true }, onEmailDeletion: { showsEmailDeletion = true })
        }
        .settingsStyle()
        .sheet(isPresented: $showsLogin) {
            LoginView { showsLogin = false }
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showsEmailDeletion) { EmailSignInView(isDeletingAccount: true) }
        .onChange(of: editsName) { _, editing in if !editing { saveName() } }
        .onDisappear(perform: saveName)
        .sheet(isPresented: $picksAvatar) {
            AvatarPicker(name: displayName, selection: avatar, onPick: pickAvatar)
        }
    }

    private var displayName: String { name.isEmpty ? String(localized: "Me") : name }

    private func saveName() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name != (try? AppServices.store.profile()?.displayName) else { return }
        do {
            try AppServices.store.setProfileName(name)
            nameError = nil
        } catch {
            nameError = NetworkFailure.message(error)
        }
    }

    private func pickAvatar(_ key: String?) {
        do {
            saveName()
            try AppServices.store.setProfileAvatar(key)
            avatar = key
        } catch {
            nameError = NetworkFailure.message(error)
        }
    }
}

final class ProfileViewController: UIHostingController<ProfileView> {
    init() {
        super.init(rootView: ProfileView())
        title = String(localized: "Profile Details")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
