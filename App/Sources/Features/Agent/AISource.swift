import AgentClient
import Foundation
import UIKit
import LedgerDomain
import LedgerSync
import Observation

enum AISource: String, CaseIterable, Identifiable {
    // Older versions stored "lobehub" under "ai.source" (no longer read) or debugKey; it no longer decodes, so those devices use cloud.
    case cloud, local

    static let debugKey = "debug.aiSource"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cloud: String(localized: "Cloud")
        case .local: String(localized: "Local")
        }
    }

    @MainActor static var current: AISource {
        if DeveloperMode.isAvailable {
            let forced = AISource(rawValue: UserDefaults.standard.string(forKey: debugKey) ?? "")
            if DeveloperMode.isSandbox { return .local }
            if let forced { return forced }
        }
        return .cloud
    }

    static var selectable: [AISource] {
        guard DeveloperMode.isAvailable else { return [.cloud] }
        return DeveloperMode.isSandbox ? [.local] : allCases
    }

    @MainActor static var isCloud: Bool { current == .cloud }

    @MainActor static var isEnabled: Bool { AIPreference.shared.isEnabled }

    @MainActor static var groupAgentReady: Bool { isEnabled && current == .cloud && AccountModel.shared.isSignedIn }

    @MainActor static var needsSignIn: Bool { isEnabled && current != .local && !DeveloperMode.isSandbox && !AccountModel.shared.hasLiveSession }

    @MainActor static var signInNotice: String {
        AccountModel.shared.isSessionExpired ? String(localized: "Sign-in expired. Please sign in again.") : String(localized: "Sign in to use AI · free points once")
    }

    static var sessionToken: String? {
        Keychain.read(account: AccountModel.sessionKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    @MainActor static var unavailableReason: String? {
        #if DEBUG
        if PromoScene.launched != nil { return nil }
        #endif
        guard isEnabled else { return String(localized: "AI is turned off. Turn it on in Settings.") }
        return switch current {
        case .cloud: AppServices.relay.compatibility.requiresUpgrade ? String(localized: "Update Nyatabi to use this online feature.") : AccountModel.shared.hasLiveSession ? nil : signInNotice
        case .local: AgentSettings.load().isConfigured ? nil : String(localized: "Local AI isn't set up. Tap to set it up.")
        }
    }

    @MainActor static func settingsController() -> UIViewController {
        if current == .local { return LocalAISettingsViewController() }
        return AgentSettingsViewController()
    }
}

enum LocalAgent {
    static func credentials(conversationId: EntityID) async throws -> (model: AgentModel, apiKey: String) {
        try await AIPrivacy.shared.require()
        let settings = AgentSettings.load()
        return (try settings.configuration(conversationId: conversationId, systemPrompt: "").model, settings.apiKey)
    }
}

@MainActor @Observable
final class AIPreference {
    static let shared = AIPreference()
    private static let key = "ai.enabled"

    var isEnabled: Bool { didSet { UserDefaults.standard.set(isEnabled, forKey: Self.key); if !isEnabled { ShareCredentials.clear() } } }

    private init() { isEnabled = UserDefaults.standard.object(forKey: Self.key) as? Bool ?? true }
}

extension UIAlertController {
    @MainActor func addLocalAISettings(from controller: UIViewController) {
        guard AISource.current == .local, AISource.unavailableReason != nil else { return }
        addAction(UIAlertAction(title: String(localized: "Settings"), style: .default) { [weak controller] _ in
            controller?.navigationController?.pushViewController(AISource.settingsController(), animated: true)
        })
    }
}
