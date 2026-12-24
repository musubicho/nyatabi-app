import AgentClient
import Foundation
import UIKit
import LedgerDomain
import LedgerSync
import Observation

enum AISource: String, CaseIterable, Identifiable {
    case cloud, local, lobehub

    static let debugKey = "debug.aiSource"
    static let choiceKey = "ai.source"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cloud: String(localized: "Cloud")
        case .local: String(localized: "Local")
        case .lobehub: "LobeHub"
        }
    }

    @MainActor static var current: AISource {
        if DeveloperMode.isAvailable {
            let forced = AISource(rawValue: UserDefaults.standard.string(forKey: debugKey) ?? "")
            if DeveloperMode.isSandbox, forced ?? .cloud == .cloud { return LobeHubAccount.shared.isSignedIn ? .lobehub : .local }
            if let forced { return forced }
        }
        guard AccountModel.shared.provider == .lobehub, LobeHubAccount.shared.isSignedIn else { return .cloud }
        return UserDefaults.standard.string(forKey: choiceKey) == AISource.lobehub.rawValue ? .lobehub : .cloud
    }

    static var selectable: [AISource] {
        guard DeveloperMode.isAvailable else { return [.cloud, .lobehub] }
        return DeveloperMode.isSandbox ? [.local, .lobehub] : allCases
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
        case .lobehub: LobeHubAccount.shared.isSignedIn ? nil : String(localized: "Sign in to LobeHub to use the AI assistant")
        }
    }

    @MainActor static func settingsController() -> UIViewController {
        if current == .local { return LocalAISettingsViewController() }
        return AgentSettingsViewController()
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
