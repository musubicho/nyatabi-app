#if DEV
import SwiftUI

// Mirrors Server/scripts/dev-accounts.ts; `pnpm account:seed-dev` creates them on the local server.
enum DevAccounts {
    struct Account: Identifiable {
        var id: String
        var name: String
        var email: String
    }

    static let password = "nyatabi-local-dev-password"
    static let all = [
        Account(id: "dev-neko", name: "neko", email: "neko@dev.nyatabi.local"),
        Account(id: "dev-xiaowang", name: "Xiao Wang", email: "xiaowang@dev.nyatabi.local"),
        Account(id: "dev-xiaoli", name: "Xiao Li", email: "xiaoli@dev.nyatabi.local"),
    ]
}

struct DevAccountButtons: View {
    var height: CGFloat
    var fill: Color
    @State private var account = AccountModel.shared

    var body: some View {
        HStack(spacing: Spacing.s) {
            ForEach(DevAccounts.all) { dev in
                Button { account.signInWithEmail(email: dev.email, password: DevAccounts.password) } label: { Text(verbatim: dev.name) }
                    .accessibilityIdentifier("sign-in-dev-\(dev.id)")
            }
        }
        .font(.headline)
        .buttonStyle(ProviderButtonStyle(height: height, fill: fill))
    }
}
#endif
