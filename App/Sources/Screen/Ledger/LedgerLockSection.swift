import LedgerDomain
import LedgerPersistence
import LocalAuthentication
import SwiftUI

struct LedgerLockSection: View {
    let ledgerId: EntityID
    @State private var access = LedgerAccess.shared
    @State private var error: String?
    @State private var changing = false

    var body: some View {
        Section {
            Toggle("Require Face ID or Passcode", isOn: Binding(
                get: { access.protectedIds.contains(ledgerId) },
                set: { enabled in
                    changing = true
                    Task {
                        defer { changing = false }
                        do {
                            _ = try await access.setProtected(enabled, for: ledgerId)
                            error = nil
                        } catch let failure as LAError where [.userCancel, .systemCancel, .appCancel].contains(failure.code) {
                            error = nil
                        } catch let failure {
                            error = NetworkFailure.message(failure)
                        }
                    }
                }))
                .disabled(access.authenticating || changing)
                .accessibilityIdentifier("ledger-lock-toggle")
            if let error { Text(error).foregroundStyle(.red) }
        } header: {
            Text("Privacy")
        } footer: {
            Text("Protects access on this device. The ledger locks when Nyatabi goes into the background. Your companions' devices keep their own settings.")
        }
        .listRowBackground(Color.cardBackground)
        .environment(\.isEnabled, true)
    }
}
