import LedgerPersistence
import Foundation
import LedgerSync
import SwiftUI
import UIKit

@MainActor
final class AIPrivacy {
    static let shared = AIPrivacy()
    private let recordsKey = "privacy.ai.grants"
    private let blockedCloudKey = "privacy.ai.cloudBlocked"
    static let cloudGrantKey = "privacy.ai.cloudGrant"
    // The last cloud grant the server confirmed, kept across launches so an AI action doesn't wait on GET /privacy/ai. The server still
    // checks consent on every model request: a refused reply calls forgetCloudGrant, and Settings → Privacy always asks the server.
    private var cloudDisclosure: Disclosure? {
        didSet { storeCloudGrant() }
    }
    private var pending: Task<Bool, Error>?
    private weak var prompt: UIViewController?
    private var decision: CheckedContinuation<(allowed: Bool, cloudSync: Bool), Never>?
    private var cancellations: [UUID: () -> Void] = [:]
    private var warming = false

    struct Disclosure {
        var source: AISource
        var account: String
        var version: String
        var processors: [AIProcessor]
        var granted: Bool
        var key: String { "\(source.rawValue):\(account):\(version)" }
    }

    private struct Grant: Codable {
        var grantedAt: Date
        var processors: [AIProcessor]
    }

    private struct CloudGrant: Codable {
        var account: String
        var version: String
        var processors: [AIProcessor]
    }

    init() {
        cloudDisclosure = Keychain.read(account: Self.cloudGrantKey)
            .flatMap { try? JSONDecoder().decode(CloudGrant.self, from: Data($0.utf8)) }
            .map { Disclosure(source: .cloud, account: $0.account, version: $0.version, processors: $0.processors, granted: true) }
    }

    private func storeCloudGrant() {
        let grant = cloudDisclosure.flatMap { $0.granted ? CloudGrant(account: $0.account, version: $0.version, processors: $0.processors) : nil }
        Keychain.write(grant.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "", account: Self.cloudGrantKey)
    }

    private var records: [String: Grant] {
        get { Keychain.read(account: recordsKey).flatMap { try? JSONDecoder().decode([String: Grant].self, from: Data($0.utf8)) } ?? [:] }
        set { Keychain.write(String(decoding: (try? JSONEncoder().encode(newValue)) ?? Data("{}".utf8), as: UTF8.self), account: recordsKey) }
    }

    private var blockedCloudAccounts: Set<String> {
        get { Set(Keychain.read(account: blockedCloudKey).flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []) }
        set { Keychain.write(String(decoding: (try? JSONEncoder().encode(Array(newValue))) ?? Data("[]".utf8), as: UTF8.self), account: blockedCloudKey) }
    }

    private var accountId: String? { Keychain.read(account: AccountModel.userIdKey).flatMap { $0.isEmpty ? nil : $0 } }

    private func localDisclosure() throws -> Disclosure {
        let source = AISource.current
        let account: String
        let endpoint: String
        let name: String
        switch source {
        case .cloud: throw AIPrivacyError.required
        case .lobehub:
            guard LobeHubAccount.shared.isSignedIn,
                  let subject = Keychain.read(account: "lobehub.subject"), !subject.isEmpty,
                  let chosen = LobeHub.storedModel else { throw AIPrivacyError.required }
            account = subject
            endpoint = LobeHub.client.baseURL.absoluteString
            // The selected provider is shown alongside LobeHub, which routes the request.
            let provider = chosen.id.hasPrefix("deepseek") ? "DeepSeek" : chosen.id.hasPrefix("gemini") ? "Google" : chosen.id.hasPrefix("claude") ? "Anthropic" : chosen.name
            name = "LobeHub · \(provider) · \(chosen.name)"
        case .local:
            let settings = AgentSettings.load()
            account = AppServices.store.actorId.description
            endpoint = settings.provider == .anthropic ? "https://api.anthropic.com" : settings.baseURL
            name = URL(string: endpoint)?.host ?? endpoint
        }
        // Switching model, endpoint or key keeps the grant (2026-12-26): only another source or account asks again. Grants saved
        // before then are keyed by a hash of the setup, so any grant of this source and account counts.
        var disclosure = Disclosure(source: source, account: account, version: Self.localConsentVersion,
                                    processors: [AIProcessor(kind: "model", name: name, host: URL(string: endpoint)?.host ?? endpoint)], granted: false)
        disclosure.granted = hasLocalGrant(disclosure)
        return disclosure
    }

    private static let localConsentVersion = "local-1"

    private func hasLocalGrant(_ disclosure: Disclosure) -> Bool {
        records.keys.contains { $0.hasPrefix("\(disclosure.source.rawValue):\(disclosure.account):") }
    }

    // A known cloud grant answers without the network; refresh asks the server anyway (Settings → Privacy).
    func disclosure(refresh: Bool = false) async throws -> Disclosure {
        if AISource.isCloud {
            guard let token = AISource.sessionToken else { throw RelayError.notSignedIn }
            if !refresh, let known = knownDisclosure, known.granted { return known }
            let status = try await AppServices.relay.aiConsent(sessionToken: token)
            guard token == AISource.sessionToken, AISource.isCloud else { throw CancellationError() }
            Keychain.write(status.userId, account: AccountModel.userIdKey)
            let result = Disclosure(source: .cloud, account: status.userId, version: status.version, processors: status.processors, granted: status.granted && !blockedCloudAccounts.contains(status.userId))
            cloudDisclosure = result
            return result
        }
        if AISource.current == .lobehub {
            let info = try await LobeHub.client.account()
            guard let subject = info.id, !subject.isEmpty else { throw LobeHubError.signedOut }
            Keychain.write(subject, account: "lobehub.subject")
            _ = try await LobeHub.selectedModel()
        }
        return try localDisclosure()
    }

    var canPrepareReceiptSharing: Bool {
        if AISource.isCloud { return accountId.map { !blockedCloudAccounts.contains($0) } ?? false }
        return isAuthorized
    }

    var isAuthorized: Bool { knownDisclosure?.granted == true }

    var knownDisclosure: Disclosure? {
        guard AISource.isCloud else { return try? localDisclosure() }
        guard let accountId, cloudDisclosure?.account == accountId else { return nil }
        return cloudDisclosure
    }

    // Asks the server before the first AI action when no grant is stored yet, so that tap usually finds it known and runs at once.
    func warmUp() {
        guard AISource.isCloud, AISource.sessionToken != nil, knownDisclosure == nil, pending == nil, !warming else { return }
        warming = true
        Task {
            defer { warming = false }
            _ = try? await disclosure()
        }
    }

    // The server refused a reply for consent: the stored grant is stale, so the next AI action asks again.
    func forgetCloudGrant() {
        cloudDisclosure = nil
    }

    func require() async throws {
        if AISource.isCloud {
            guard try await disclosure().granted else { throw AIPrivacyError.required }
        } else {
            guard try localDisclosure().granted else { throw AIPrivacyError.required }
        }
        try Task.checkCancellation()
    }

    func allowsCloud() async -> Bool {
        guard AISource.isCloud else { return false }
        return (try? await disclosure().granted) == true
    }

    func authorize(from presenter: UIViewController) async throws -> Bool {
        if let pending {
            if decision != nil, prompt?.presentingViewController == nil {
                finishDecision(false)
                _ = try? await pending.value
            } else { return try await pending.value }
        }
        let task = Task { @MainActor in
            let shown = try await disclosure()
            if shown.granted { return true }
            guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else { return false }
            let offersCloudSync = shown.source == .cloud && !AccountModel.shared.cloudSync
            let choice = await withCheckedContinuation { continuation in
                let sheet = AIConsentSheet.controller(disclosure: shown, offersCloudSync: offersCloudSync) { [weak self] allowed, cloudSync in
                    self?.prompt?.dismiss(animated: true)
                    self?.finishDecision(allowed, cloudSync: cloudSync)
                }
                decision = continuation
                prompt = sheet
                presenter.view.endEditing(true)
                presenter.present(sheet, animated: true)
            }
            guard choice.allowed else { return false }
            try Task.checkCancellation()
            let current = try await disclosure()
            guard current.key == shown.key else { throw AIPrivacyError.changed }
            if shown.source == .cloud {
                guard let token = AISource.sessionToken else { throw RelayError.notSignedIn }
                let granted: AIConsentStatus
                do { granted = try await AppServices.relay.grantAIConsent(sessionToken: token, version: shown.version) }
                catch RelayError.rejected(409, _) { throw AIPrivacyError.changed }
                guard token == AISource.sessionToken, AISource.isCloud, granted.userId == shown.account else { throw CancellationError() }
                if granted.granted { blockedCloudAccounts.remove(shown.account) }
                cloudDisclosure = shown
                cloudDisclosure?.granted = granted.granted
                // Consent stands even if this fails; Settings → Privacy then shows the switch off.
                if granted.granted, choice.cloudSync { Task { try? await AccountModel.shared.setCloudSync(true) } }
                return granted.granted
            }
            records[shown.key] = Grant(grantedAt: Date(), processors: shown.processors)
            return true
        }
        pending = task
        defer { if pending == task { pending = nil; decision = nil; prompt = nil } }
        return try await task.value
    }

    private func finishDecision(_ allowed: Bool, cloudSync: Bool = false) {
        let saved = decision
        decision = nil
        saved?.resume(returning: (allowed, cloudSync))
    }

    func authorizeFromTop() async throws -> Bool {
        guard var presenter = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController else { return false }
        while true {
            if let presented = presenter.presentedViewController { presenter = presented }
            else if let navigation = presenter as? UINavigationController, let visible = navigation.visibleViewController { presenter = visible }
            else if let tabs = presenter as? UITabBarController, let selected = tabs.selectedViewController { presenter = selected }
            else { break }
        }
        return try await authorize(from: presenter)
    }

    func requestAuthorization() async throws -> @Sendable () async throws -> Void {
        let granted = try await disclosure()
        guard granted.granted else { throw AIPrivacyError.required }
        return { @MainActor in
            guard AISource.current == granted.source,
                  try self.localDisclosure().key == granted.key,
                  self.hasLocalGrant(granted) else { throw AIPrivacyError.required }
            try Task.checkCancellation()
        }
    }

    func revoke() async throws {
        stopAll()
        records = [:]
        if let accountId { blockedCloudAccounts.insert(accountId) }
        if let token = AISource.sessionToken {
            do { _ = try await AppServices.relay.revokeAIConsent(sessionToken: token) }
            catch { throw AIPrivacyError.withdrawalPending }
        }
    }

    func register(_ cancel: @escaping () -> Void) -> UUID {
        let id = UUID(); cancellations[id] = cancel; return id
    }
    func unregister(_ id: UUID) { cancellations[id] = nil }
    func stopAll() {
        ShareCredentials.clear()
        prompt?.dismiss(animated: true)
        finishDecision(false)
        pending?.cancel()
        cloudDisclosure = nil
        for cancel in Array(cancellations.values) { cancel() }
    }
}

enum AIPrivacyError: LocalizedError {
    case required, changed, withdrawalPending
    var errorDescription: String? {
        switch self {
        case .required: String(localized: "Allow AI data sharing in Settings → Privacy before using AI. You can still record expenses manually.")
        case .changed: String(localized: "The AI service changed. Review its data sharing details and try again.")
        case .withdrawalPending: String(localized: "AI is blocked on this device. Cloud withdrawal could not be confirmed; retry when connected to stop AI on your other devices too.")
        }
    }
}

extension UIViewController {
    // A grant already known runs the work in the tap's frame; the server checks consent again on every model request, so a
    // stale grant only fails that reply (CloudAgent then forgets it). Otherwise the work waits for the server or the consent sheet, and
    // declined runs when that ends without it, so a caller that showed progress on the tap can put its UI back.
    // reportsErrors: false leaves a failed check to the caller's own mark (a held message shows a red ! instead of an alert).
    func withAIConsent(_ work: @escaping @MainActor () -> Void, declined: @escaping @MainActor () -> Void = {}, reportsErrors: Bool = true) {
        #if DEBUG
        if PromoScene.launched != nil { return work() }
        #endif
        if AIPrivacy.shared.isAuthorized { return work() }
        Task { [weak self] in
            guard let self else { return }
            do {
                if try await AIPrivacy.shared.authorize(from: self) { work() } else { declined() }
            } catch is CancellationError {
                declined()
            } catch {
                declined()
                guard reportsErrors else { return }
                let alert = UIAlertController(title: String(localized: "Couldn't check AI permission"), message: NetworkFailure.message(error), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
                present(alert, animated: true)
            }
        }
    }
}
