import LedgerPersistence
import Foundation
import LedgerSync
import Observation

enum LobeHub {
    static let clientId: String = {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-lobehub-client-id"), arguments.indices.contains(index + 1) { return arguments[index + 1] }
        #endif
        return "lca_H8uzS6VCzE95NasjGTKpOJQ0"
    }()

    static let refreshAccount = "lobehub.refresh"

    static let client: LobeHubClient = {
        var injected: String?
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-lobehub-access-token"), arguments.indices.contains(index + 1) {
            injected = arguments[index + 1]
            Keychain.write("debug-injected", account: refreshAccount)
        }
        #endif
        return LobeHubClient(clientId: clientId, accessToken: injected,
                             loadRefreshToken: { refreshToken() },
                             saveRefreshToken: { token in
                                 do {
                                     try ShareCredentials.setSecret(token, account: ShareCredentials.refreshAccount)
                                     Keychain.write("", account: refreshAccount)
                                 } catch { Keychain.write(token ?? "", account: refreshAccount) }
                             })
    }()

    private static func refreshToken() -> String? {
        if let shared = ShareCredentials.secret(ShareCredentials.refreshAccount) { return shared }
        guard let legacy = Keychain.read(account: refreshAccount), !legacy.isEmpty else { return nil }
        do {
            try ShareCredentials.setSecret(legacy, account: ShareCredentials.refreshAccount)
            Keychain.write("", account: refreshAccount)
        } catch { return legacy }
        return legacy
    }
}

@MainActor @Observable
final class LobeHubAccount {
    static let shared = LobeHubAccount()

    private(set) var isSignedIn = LobeHub.client.isSignedIn
    var verificationURL: URL?
    var message: String?
    private var polling: Task<Void, Never>?

    func signIn(onConnected: @escaping @MainActor () -> Void) {
        message = nil
        polling?.cancel()
        polling = Task {
            do {
                let login = try await LobeHub.client.startDeviceLogin()
                verificationURL = login.verificationURL
                var interval = login.interval
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(interval))
                    switch try await LobeHub.client.poll(login) {
                    case .pending: continue
                    case .slowDown: interval += 5
                    case .connected:
                        verificationURL = nil
                        isSignedIn = true
                        onConnected()
                        return
                    case .denied:
                        verificationURL = nil
                        message = String(localized: "LobeHub authorization was canceled")
                        return
                    case .expired:
                        verificationURL = nil
                        message = String(localized: "Sign-in expired. Please sign in again.")
                        return
                    }
                }
            } catch is CancellationError {
            } catch {
                verificationURL = nil
                message = NetworkFailure.message(error)
            }
        }
    }

    func cancelSignIn() {
        polling?.cancel()
        polling = nil
        verificationURL = nil
    }

    func signOut() async {
        AIPrivacy.shared.stopAll()
        await LobeHub.client.signOut()
        isSignedIn = false
    }
}
