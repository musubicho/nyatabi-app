import AppDiagnostics
import AuthenticationServices
import CryptoKit
import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync
import Observation
import UIKit

@MainActor @Observable
final class AccountModel {
    enum Provider: String { case apple, lobehub, email }

    static let shared = AccountModel()
    nonisolated static let sessionKey = "account.session"
    nonisolated static let providerKey = "account.provider"
    nonisolated static let userIdKey = "account.userId"
    nonisolated static let sessionRefusedKey = "account.sessionRefused"

    private(set) var provider: Provider? = Keychain.read(account: sessionKey).map { _ in
        Provider(rawValue: Keychain.read(account: providerKey) ?? "") ?? .apple
    }
    private(set) var isBusy = false
    private(set) var cloudSync = false
    var message: String?

    // The relay refused the stored session, usually because it lapsed while the app went unused. The account, its ledgers and
    // the device binding stay; only calls made with the session (AI, billing, memories) need a fresh sign-in.
    private var sessionRefused = UserDefaults.standard.bool(forKey: sessionRefusedKey) {
        didSet { UserDefaults.standard.set(sessionRefused, forKey: Self.sessionRefusedKey) }
    }

    var isSignedIn: Bool { provider != nil }
    var isSessionExpired: Bool { isSignedIn && sessionRefused }
    var hasLiveSession: Bool { isSignedIn && !sessionRefused }

    static func watchSessionRefusals() {
        AppServices.relay.onSessionRejected { token in Task { @MainActor in shared.sessionRejected(token) } }
    }

    func sessionRejected(_ token: String) {
        guard isSignedIn, !sessionRefused, token == Keychain.read(account: Self.sessionKey) else { return }
        sessionRefused = true
    }

    func signInWithApple() {
        guard ServerUpgradeNotice.requireServerFeatures() else { return }
        run {
            let request = ASAuthorizationAppleIDProvider().createRequest()
            let nonce = Self.prepare(request)
            let idToken = try Self.credential(try await NetworkDiagnostics.measure("auth.apple") { try await AppleAuthorization().perform(request) }).idToken
            try await self.complete(session: try await AppServices.relay.signIn(appleIdToken: idToken, nonce: nonce), as: .apple)
        }
    }

    func signInWithLobeHub() {
        guard ServerUpgradeNotice.requireServerFeatures() else { return }
        message = nil
        LobeHubAccount.shared.signIn { [self] in
            run {
                do {
                    try await self.complete(session: try await Self.lobehubSession(), as: .lobehub)
                } catch {
                    let otherAccount = if case RelayError.rejected(409, _) = error { true } else { false }
                    if !self.isSignedIn || otherAccount { await LobeHubAccount.shared.signOut() }
                    throw error
                }
            }
        }
    }

    func signInWithEmail(email: String, password: String) {
        run {
            try await self.complete(session: try await Self.emailSession(email: email, password: password).token, as: .email)
        }
    }

    private static func emailSession(email: String, password: String) async throws -> (token: String, userId: String) {
        do {
            return try await AppServices.relay.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), password: password)
        } catch RelayError.unauthorized {
            throw AccountError.emailRejected
        }
    }

    #if DEBUG
    func signIn(debugSession session: String) {
        let arguments = ProcessInfo.processInfo.arguments
        let provider = arguments.firstIndex(of: "-account-provider").flatMap { arguments.indices.contains($0 + 1) ? Provider(rawValue: arguments[$0 + 1]) : nil }
        run { try await self.complete(session: session, as: provider ?? .apple) }
    }
    #endif

    private func complete(session: String, as provider: Provider) async throws {
        let account = try await Self.bind(session, conflict: nil)
        Keychain.write(session, account: Self.sessionKey)
        Keychain.write(provider.rawValue, account: Self.providerKey)
        self.provider = provider
        sessionRefused = false
        Keychain.write(account.userId, account: Self.userIdKey)
        try await Self.syncAccount(account)
        await AppServices.sync.refresh()
        await PushNotifications.shared.refresh()
    }

    func signOut() {
        run {
            try await AppServices.relay.signOut(sessionToken: Keychain.read(account: Self.sessionKey))
            await Self.forgetSession()
            await AppServices.sync.refresh()
        }
    }

    func deleteAccount(email: String? = nil, password: String? = nil) {
        run {
            let soloLedgerIds: [EntityID]
            if self.provider == .email {
                guard let email, let password else { throw AccountError.emailRejected }
                let authenticated = try await Self.emailSession(email: email, password: password)
                guard authenticated.userId == Keychain.read(account: Self.userIdKey) else {
                    await AppServices.relay.endSession(authenticated.token)
                    throw AccountError.otherEmail
                }
                let session = authenticated.token
                do {
                    soloLedgerIds = try await AppServices.relay.deleteAccount(sessionToken: session)
                } catch {
                    await AppServices.relay.endSession(session)
                    throw error
                }
            } else if self.provider == .lobehub {
                let session = try await Self.lobehubSession()
                _ = try await Self.bind(session, conflict: AccountError.otherLobeHub)
                soloLedgerIds = try await AppServices.relay.deleteAccount(sessionToken: session, lobehubRefreshToken: Keychain.read(account: LobeHub.refreshAccount))
                await LobeHubAccount.shared.signOut()
            } else {
                let request = ASAuthorizationAppleIDProvider().createRequest()
                let nonce = Self.prepare(request)
                let credential = try Self.credential(try await NetworkDiagnostics.measure("auth.apple") { try await AppleAuthorization().perform(request) })
                let session = try await AppServices.relay.signIn(appleIdToken: credential.idToken, nonce: nonce)
                _ = try await Self.bind(session, conflict: AccountError.otherAppleID)
                soloLedgerIds = try await AppServices.relay.deleteAccount(sessionToken: session, authorizationCode: credential.code)
            }
            try AppServices.store.detachAccount(soloLedgerIds: soloLedgerIds)
            await Self.forgetSession()
            await AppServices.sync.refresh()
        }
    }

    private static func lobehubSession() async throws -> String {
        do {
            return try await AppServices.relay.signIn(lobehubAccessToken: try await LobeHub.client.accessToken())
        } catch RelayError.unauthorized {
            throw AccountError.lobehubRejected
        }
    }

    private static func forgetSession() async {
        AIPrivacy.shared.stopAll()
        try? BillingModel.shared.signedOut()
        try? AppServices.store.resetChatSync()
        try? await AppServices.group.wipe()
        GroupImageCache.shared.clear()
        await AppServices.group.setAccount(userId: nil)
        CompanionLocations.shared.forgetAccount()
        GroupAgentSync.shared.reset()
        for folder in [AppServices.groupDrafts, GroupMapSnapshot.directory] { try? FileManager.default.removeItem(at: folder) }
        if shared.provider == .lobehub { await LobeHubAccount.shared.signOut() }
        Keychain.write("", account: sessionKey)
        Keychain.write("", account: providerKey)
        Keychain.write("", account: userIdKey)
        UserDefaults.standard.removeObject(forKey: AISource.choiceKey)
        shared.provider = nil
        shared.sessionRefused = false
        shared.cloudSync = false
    }

    func setCloudSync(_ enabled: Bool) async throws {
        AppServices.startSync()
        try await AppServices.sync.setCloudSync(enabled)
        cloudSync = enabled
    }

    private static var resuming: Task<Bool, Never>?
    private var work: Task<Void, Never>?

    static func pauseForRestore() async {
        shared.work?.cancel()
        await shared.work?.value
        resuming?.cancel()
        await resuming?.value
        resuming = nil
    }

    @discardableResult
    nonisolated static func resume() async -> Bool {
        guard !AppServices.isRestoring else { return false }
        let task = await MainActor.run {
            if let resuming { return resuming }
            let task = Task.detached { await resumeOnce() }
            resuming = task
            return task
        }
        let resumed = await task.value
        await MainActor.run { if resuming == task { resuming = nil } }
        return resumed
    }

    private nonisolated static func resumeOnce() async -> Bool {
        do {
            guard let account = try await keptAccount() else { return true }
            try await syncAccount(account)
            return true
        } catch {
            await NetworkDiagnostics.shared.record(.init("account.resume"), phase: "failed", error: error)
            return false
        }
    }

    nonisolated static func keptAccount() async throws -> RelayAccount? {
        guard let session = Keychain.read(account: sessionKey) else { return nil }
        if let account = try await AppServices.relay.account() { return account }
        do {
            return try await bind(session, conflict: nil)
        } catch RelayError.unauthorized {
            await forgetSession()
            return nil
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        message = nil
        self.work = Task {
            defer { isBusy = false; self.work = nil }
            do { try await work() }
            catch is CancellationError {}
            catch {
                await NetworkDiagnostics.shared.record(.init("account.action"), phase: "failed", error: error)
                message = Self.message(for: error)
            }
        }
    }

    private nonisolated static func syncAccount(_ account: RelayAccount) async throws {
        try Task.checkCancellation()
        guard !AppServices.isRestoring else { throw CancellationError() }
        Keychain.write(account.userId, account: userIdKey)
        try AppServices.store.adoptUnboundGroupPhotos(accountId: account.userId)
        await AppServices.group.setAccount(userId: account.userId)
        await MainActor.run {
            shared.cloudSync = account.cloudSync
            GroupAgentSync.shared.adopt(account)
            WeatherReminders.shared.adopt(account)
        }
        guard !DeveloperMode.isSandbox else { return }
        if AppServices.needsDataRecovery { await BillingModel.shared.refresh(); return }
        await AppServices.startSync()
        let store = AppServices.store, sync = AppServices.sync
        let restoredAuthors = try store.backupAuthors(accountId: account.userId)
        try store.setBillingActors(account.deviceIds + restoredAuthors)
        if try store.backupRecoveryPending() {
            try await sync.recoverBackup(accountId: account.userId, ledgerIds: account.ledgerIds, deviceIds: account.deviceIds, cloudSync: account.cloudSync)
        } else {
            if account.cloudSync { try await sync.shareLocalLedgers() }
            try await sync.restore(ledgerIds: account.ledgerIds, claimingFrom: account.deviceIds + restoredAuthors)
        }
        try Task.checkCancellation()
        guard !AppServices.isRestoring else { throw CancellationError() }
        await ChatHistoryTransfer.requestIfNew(account)
        await BillingModel.shared.refresh()
    }

    private static func bind(_ session: String, conflict: Error?) async throws -> RelayAccount {
        do {
            do {
                return try await AppServices.relay.bindDevice(sessionToken: session)
            } catch RelayError.unauthorized {
                _ = try? await AppServices.relay.account()
                return try await AppServices.relay.bindDevice(sessionToken: session)
            }
        } catch RelayError.rejected(409, let code) {
            await AppServices.relay.endSession(session)
            throw conflict ?? RelayError.rejected(409, code)
        }
    }

    private static func prepare(_ request: ASAuthorizationAppleIDRequest) -> String {
        let raw = UUID().uuidString
        request.requestedScopes = [.email]
        request.nonce = SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        return raw
    }

    private static func credential(_ authorization: ASAuthorization) throws -> (idToken: String, code: String) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let idToken = credential.identityToken.map({ String(decoding: $0, as: UTF8.self) }),
              let code = credential.authorizationCode.map({ String(decoding: $0, as: UTF8.self) })
        else { throw RelayError.missingCredential }
        return (idToken, code)
    }

    private static func message(for error: Error) -> String? {
        if (error as? ASAuthorizationError)?.code == .canceled { return nil }
        switch error as? AccountError {
        case .otherAppleID: return String(localized: "Use the Apple ID you're signed in with")
        case .otherLobeHub: return String(localized: "Use the LobeHub account you're signed in with")
        case .lobehubRejected: return String(localized: "LobeHub sign-in failed. Please try again.")
        case .emailRejected: return String(localized: "The email or password is incorrect.")
        case .otherEmail: return String(localized: "Use the email account you're signed in with")
        case nil: break
        }
        let text: String? = switch error as? RelayError {
        case .unauthorized, .notSignedIn, .recoveryPending, .missingCredential: String(localized: "Sign in with Apple failed. Please try again.")
        case .rejected(409, _): String(localized: "This device is signed in to another account")
        case .forbidden: String(localized: "Sign-in expired. Please sign in again.")
        case .server(502, _): String(localized: "Apple can't finish deleting the account right now. Please try again later.")
        default: nil
        }
        return text.map { NetworkFailure.withCode($0, error) } ?? AppServices.syncMessage(for: error)
    }
}

// Codes reach exported diagnostics; never renumber.
private enum AccountError: Error, CustomNSError {
    case otherAppleID, otherLobeHub, lobehubRejected, emailRejected, otherEmail

    static var errorDomain: String { "Nyatabi.AccountError" }

    var errorCode: Int {
        switch self {
        case .otherAppleID: 1
        case .otherLobeHub: 2
        case .lobehubRejected: 3
        case .emailRejected: 4
        case .otherEmail: 5
        }
    }
}
