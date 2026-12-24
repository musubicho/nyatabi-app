import SwiftUI

struct EmailSignInView: View {
    var isDeletingAccount = false
    @Environment(\.dismiss) private var dismiss
    @State private var account = AccountModel.shared
    @State private var email = ""
    @State private var password = ""
    @FocusState private var field: Field?

    private enum Field { case email, password }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($field, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { field = .password }
                        .accessibilityIdentifier("email-sign-in-address")
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .focused($field, equals: .password)
                        .submitLabel(.go)
                        .onSubmit { submit() }
                        .accessibilityIdentifier("email-sign-in-password")
                } footer: {
                    if isDeletingAccount {
                        Text("Enter your account's email and password to confirm deletion.")
                    } else {
                        Text("Only pre-created accounts can sign in with email. Registration is not available.")
                    }
                }
                Section {
                    Button(role: isDeletingAccount ? .destructive : nil, action: submit) {
                        HStack {
                            if isDeletingAccount { Text("Delete Account") } else { Text("Sign In") }
                            Spacer()
                            if account.isBusy { ProgressView() }
                        }
                    }
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("email-sign-in-submit")
                } footer: {
                    if let message = account.message {
                        Text(message).foregroundStyle(.red).accessibilityIdentifier("email-sign-in-error")
                    }
                }
            }
            .disabled(account.isBusy)
            .navigationTitle(isDeletingAccount ? String(localized: "Delete Account") : String(localized: "Email sign-in"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(account.isBusy)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(account.isBusy)
        .onChange(of: isDeletingAccount ? !account.isSignedIn : account.hasLiveSession) { _, finished in
            if finished { dismiss() }
        }
    }

    private var canSubmit: Bool {
        !account.isBusy && email.trimmingCharacters(in: .whitespacesAndNewlines).contains("@") && !password.isEmpty
    }

    private func submit() {
        guard canSubmit else { return }
        field = nil
        if isDeletingAccount {
            account.deleteAccount(email: email, password: password)
        } else {
            account.signInWithEmail(email: email, password: password)
        }
    }
}
