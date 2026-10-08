import AuthenticationServices
import LedgerPersistence
import SwiftUI

struct ProfileCard: View {
    var profile: Profile?
    var onOpen: () -> Void
    var onLogin: () -> Void
    @State private var model = AccountModel.shared

    var body: some View {
        Section {
            Button(action: onOpen) {
                HStack(spacing: Spacing.m) {
                    AvatarBadge(name: name, avatar: profile?.avatar, size: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.title3.weight(.semibold)).foregroundStyle(Color(uiColor: .label))
                        if model.isSignedIn {
                            Label { Text(model.providerTitle) } icon: { Circle().fill(Color.matcha).frame(width: 7, height: 7) }
                                .labelStyle(DotLabelStyle())
                        } else {
                            Text("Not signed in · ledgers are only on this iPhone")
                        }
                    }
                    .font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
                    Spacer(minLength: Spacing.s)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
                }
                .padding(.vertical, Spacing.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Profile, \(name)")
            if !model.isSignedIn && !DeveloperMode.isSandbox {
                Button(action: onLogin) {
                    Text("Sign In").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("settings-login")
            }
        } footer: {
            if model.message != nil || (!model.isSignedIn && !DeveloperMode.isSandbox) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let message = model.message { Text(message).foregroundStyle(.red) }
                    if !model.isSignedIn && !DeveloperMode.isSandbox { Text("After you sign in, ledgers on this iPhone are uploaded to your account. Sign in on a new phone to restore them.") }
                }
            }
        }
        .listRowBackground(Color.cardBackground)
        .disabled(model.isBusy)
    }

    private var name: String {
        guard let name = profile?.displayName, !name.isEmpty else { return String(localized: "Me") }
        return name
    }
}

struct AccountSections: View {
    @State private var model = AccountModel.shared
    @State private var confirmsDeletion = false
    var onLogin: () -> Void
    var onEmailDeletion: () -> Void

    var body: some View {
        if model.isSignedIn {
            Section {
                TileRow(model.providerTitle, subtitle: String(localized: "Ledgers are synced to your account"), symbol: "checkmark.circle", color: .matcha) {
                    if model.isBusy { ProgressView() }
                }
                Button { model.signOut() } label: {
                    TileRow(String(localized: "Sign Out"), symbol: "rectangle.portrait.and.arrow.right", color: .accentColor)
                }
            } header: {
                Text("Account")
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let message = model.message { Text(message).foregroundStyle(.red) }
                    Text("After signing out, your account's ledgers become read-only on this iPhone. Sign in again to restore them.")
                }
            }
            .listRowBackground(Color.cardBackground)
            .disabled(model.isBusy)
            Section {
                Button { confirmsDeletion = true } label: {
                    TileRow(String(localized: "Delete Account"), symbol: "person.crop.circle.badge.xmark", color: .red, titleColor: .red)
                }
            } footer: {
                Text("Cloud chats and your account will be deleted; ledgers on this iPhone are kept. Cancel subscriptions in Settings.")
            }
            .listRowBackground(Color.cardBackground)
            .disabled(model.isBusy)
            .alert("Delete Account?", isPresented: $confirmsDeletion) {
                Button("Delete", role: .destructive) {
                    if model.provider == .email {
                        model.message = nil
                        onEmailDeletion()
                    } else {
                        model.deleteAccount()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Cloud chats and your account will be deleted; ledgers on this iPhone are kept. Cancel subscriptions in Settings.")
            }
        } else {
            Section {
                Button(action: onLogin) {
                    Text("Sign In").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("account-login")
            } header: {
                Text("Account")
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let message = model.message { Text(message).foregroundStyle(.red) }
                    Text("After you sign in, ledgers on this iPhone are uploaded to your account. Sign in on a new phone to restore them.")
                }
            }
            .listRowBackground(Color.cardBackground)
            .disabled(model.isBusy)
        }
    }
}

extension AccountModel {
    var providerTitle: String {
        switch provider {
        case .lobehub: String(localized: "Signed in with LobeHub")
        case .email: String(localized: "Signed in with email")
        case .apple, nil: String(localized: "Signed in with Apple")
        }
    }
}

private struct DotLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            configuration.title
        }
    }
}
