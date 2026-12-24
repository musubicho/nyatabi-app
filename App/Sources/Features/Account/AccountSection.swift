import AuthenticationServices
import LedgerPersistence
import SwiftUI

struct AccountSections: View {
    @State private var model = AccountModel.shared
    @State private var confirmsDeletion = false
    var onLogin: () -> Void
    var onEmailDeletion: () -> Void

    var body: some View {
        if model.isSignedIn {
            Section {
                if model.isSessionExpired {
                    Button(action: onLogin) {
                        TileRow(String(localized: "Sign In Again"), subtitle: String(localized: "Your sign-in expired. Sign in again to use AI."),
                                symbol: "arrow.clockwise", color: .accentColor) {
                            if model.isBusy { ProgressView() }
                        }
                    }
                    .accessibilityIdentifier("account-sign-in-again")
                } else {
                    TileRow(model.providerTitle, subtitle: String(localized: "Ledgers are synced to your account"), symbol: "checkmark.circle", color: .matcha) {
                        if model.isBusy { ProgressView() }
                    }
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
                    Text("Sign In").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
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
