import CryptoKit
import Foundation
import LedgerSync
import SwiftUI
import UIKit

@MainActor
final class AIPrivacy {
    static let shared = AIPrivacy()
    private let recordsKey = "privacy.ai.grants"
    private let blockedCloudKey = "privacy.ai.cloudBlocked"
    private var cloudKey: String?
    private var pending: Task<Bool, Error>?
    private weak var prompt: UIAlertController?
    private var decision: CheckedContinuation<Bool, Never>?
    private var cancellations: [UUID: () -> Void] = [:]

    struct Disclosure {
        var source: AISource
        var account: String
        var version: String
        var processors: [AIProcessor]
        var granted: Bool
        var key: String { "\(source.rawValue):\(account):\(version)" }
    }

    static var dataNotice: String {
        String(localized: "AI receives your messages, attached photos, relevant chat history, and ledger details such as amounts, people and itinerary. If you enable location or allow it once, it also receives your location and nearby places.")
    }
    static var memoryNotice: String {
        String(localized: "Cloud AI may send relevant conversation text and saved preferences to its memory service in the background, including dietary restrictions and health or mobility information you share. You can review and delete saved memories in Settings.")
    }
    static var choiceNotice: String {
        String(localized: "AI is optional. You can keep recording expenses manually. Withdraw permission in Settings → Privacy to stop future AI requests; data already sent is not recalled.")
    }

    private struct Grant: Codable {
        var grantedAt: Date
        var processors: [AIProcessor]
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
        let model: String
        let name: String
        let credential: String
        switch source {
        case .cloud: throw AIPrivacyError.required
        case .lobehub:
            guard LobeHubAccount.shared.isSignedIn,
                  let subject = Keychain.read(account: "lobehub.subject"), !subject.isEmpty,
                  let chosen = LobeHub.storedModel else { throw AIPrivacyError.required }
            account = subject
            endpoint = LobeHub.client.baseURL.absoluteString
            model = chosen.id
            // The selected provider is shown alongside LobeHub, which routes the request.
            let provider = chosen.id.hasPrefix("deepseek") ? "DeepSeek" : chosen.id.hasPrefix("gemini") ? "Google" : chosen.id.hasPrefix("claude") ? "Anthropic" : chosen.name
            name = "LobeHub · \(provider) · \(chosen.name)"
            credential = "lobehub"
        case .local:
            let settings = AgentSettings.load()
            account = AppServices.store.actorId.description
            endpoint = settings.provider == .anthropic ? "https://api.anthropic.com" : settings.baseURL
            model = settings.model
            name = URL(string: endpoint)?.host ?? endpoint
            credential = settings.apiKey
        }
        let version = SHA256.hash(data: Data("2026-10-03.1|\(endpoint)|\(model)|\(credential)".utf8)).map { String(format: "%02x", $0) }.joined()
        var disclosure = Disclosure(source: source, account: account, version: version,
                                    processors: [AIProcessor(kind: "model", name: name, host: URL(string: endpoint)?.host ?? endpoint)], granted: false)
        disclosure.granted = records[disclosure.key] != nil
        return disclosure
    }

    func disclosure() async throws -> Disclosure {
        if AISource.isCloud {
            guard let token = AISource.sessionToken else { throw RelayError.unauthorized }
            let status = try await AppServices.relay.aiConsent(sessionToken: token)
            guard token == AISource.sessionToken, AISource.isCloud else { throw CancellationError() }
            Keychain.write(status.userId, account: AccountModel.userIdKey)
            let result = Disclosure(source: .cloud, account: status.userId, version: status.version, processors: status.processors, granted: status.granted && !blockedCloudAccounts.contains(status.userId))
            cloudKey = result.granted ? result.key : nil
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

    var isAuthorized: Bool {
        if AISource.isCloud {
            guard let accountId, let cloudKey else { return false }
            return cloudKey.hasPrefix("cloud:\(accountId):")
        }
        return (try? localDisclosure().granted) == true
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
            let receivers = shown.processors.map { "\($0.name) (\($0.host))" }.joined(separator: "\n")
            let message = [receivers, Self.dataNotice, shown.source == .cloud ? Self.memoryNotice : nil, Self.choiceNotice].compactMap { $0 }.joined(separator: "\n\n")
            let accepted = await withCheckedContinuation { continuation in
                let alert = UIAlertController(title: String(localized: "Allow AI Data Sharing?"), message: message, preferredStyle: .alert)
                decision = continuation
                prompt = alert
                alert.addAction(UIAlertAction(title: String(localized: "Not Now"), style: .cancel) { [weak self] _ in self?.finishDecision(false) })
                alert.addAction(UIAlertAction(title: String(localized: "Allow AI"), style: .default) { [weak self] _ in self?.finishDecision(true) })
                presenter.view.endEditing(true)
                presenter.present(alert, animated: true)
            }
            guard accepted else { return false }
            try Task.checkCancellation()
            let current = try await disclosure()
            guard current.key == shown.key else { throw AIPrivacyError.changed }
            if shown.source == .cloud {
                guard let token = AISource.sessionToken else { throw RelayError.unauthorized }
                let granted: AIConsentStatus
                do { granted = try await AppServices.relay.grantAIConsent(sessionToken: token, version: shown.version) }
                catch RelayError.rejected(409, _) { throw AIPrivacyError.changed }
                guard token == AISource.sessionToken, AISource.isCloud, granted.userId == shown.account else { throw CancellationError() }
                if granted.granted { blockedCloudAccounts.remove(shown.account) }
                cloudKey = granted.granted ? shown.key : nil
                return granted.granted
            }
            records[shown.key] = Grant(grantedAt: Date(), processors: shown.processors)
            return true
        }
        pending = task
        defer { if pending == task { pending = nil; decision = nil; prompt = nil } }
        return try await task.value
    }

    private func finishDecision(_ granted: Bool) {
        let saved = decision
        decision = nil
        saved?.resume(returning: granted)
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
                  self.records[granted.key] != nil else { throw AIPrivacyError.required }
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
        prompt?.dismiss(animated: true)
        finishDecision(false)
        pending?.cancel()
        cloudKey = nil
        for cancel in Array(cancellations.values) { cancel() }
        CloudExecution.cancelAllLocal()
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
    func withAIConsent(_ work: @escaping @MainActor () -> Void) {
        Task { [weak self] in
            guard let self else { return }
            do { if try await AIPrivacy.shared.authorize(from: self) { work() } }
            catch is CancellationError { }
            catch {
                let alert = UIAlertController(title: String(localized: "Couldn't check AI permission"), message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
                present(alert, animated: true)
            }
        }
    }
}

struct AIPrivacyView: View {
    @State private var disclosure: AIPrivacy.Disclosure?
    @State private var message: String?
    @State private var busy = false
    var onAllow: () async throws -> Void

    var body: some View {
        Form {
            Section {
                Text(AIPrivacy.dataNotice)
                if AISource.isCloud { Text(AIPrivacy.memoryNotice) }
                Text(AIPrivacy.choiceNotice)
            } header: { Text("AI Data Sharing") }
            if let disclosure {
                Section {
                    ForEach(disclosure.processors) { processor in
                        VStack(alignment: .leading) { Text(processor.name); Text(processor.host).font(.footnote).foregroundStyle(.secondary) }
                    }
                    if !disclosure.granted {
                        Button("Review and Allow AI") {
                            busy = true
                            Task {
                                do { try await onAllow(); await refresh() }
                                catch { message = error.localizedDescription }
                                busy = false
                            }
                        }.accessibilityIdentifier("privacy-ai-allow")
                    }
                } header: { Text(disclosure.source.title) }
            }
            Section {
                if AIPrivacy.shared.isAuthorized || AccountModel.shared.isSignedIn {
                    Button("Withdraw All AI Permissions", role: .destructive) {
                        busy = true
                        Task {
                            do { try await AIPrivacy.shared.revoke(); await refresh() }
                            catch { message = error.localizedDescription }
                            busy = false
                        }
                    }.accessibilityIdentifier("privacy-ai-revoke")
                }
            }
            if let message { Section { Text(message).foregroundStyle(.secondary) } }
        }
        .disabled(busy)
        .settingsStyle()
        .task { await refresh() }
    }
    private func refresh() async {
        do { disclosure = try await AIPrivacy.shared.disclosure(); message = nil }
        catch { message = error.localizedDescription }
    }
}

final class AIPrivacyViewController: UIHostingController<AIPrivacyView> {
    init() {
        super.init(rootView: AIPrivacyView(onAllow: {}))
        title = String(localized: "Privacy")
        rootView = AIPrivacyView { [weak self] in
            guard let self else { return }
            _ = try await AIPrivacy.shared.authorize(from: self)
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }
}
