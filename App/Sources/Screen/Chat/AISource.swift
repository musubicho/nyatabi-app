import AgentClient
import Foundation
import UIKit
import LedgerDomain
import LedgerSync

enum AISource: String, CaseIterable, Identifiable {
    case cloud, local, lobehub

    static let debugKey = "debug.aiSource"
    static let choiceKey = "ai.source"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cloud: "云端"
        case .local: "本地"
        case .lobehub: "LobeHub"
        }
    }

    @MainActor static var current: AISource {
        #if DEBUG
        if let forced = AISource(rawValue: UserDefaults.standard.string(forKey: debugKey) ?? "") { return forced }
        #endif
        guard AccountModel.shared.provider == .lobehub, LobeHubAccount.shared.isSignedIn else { return .cloud }
        return UserDefaults.standard.string(forKey: choiceKey) == AISource.lobehub.rawValue ? .lobehub : .cloud
    }

    @MainActor static var isCloud: Bool { current == .cloud }

    @MainActor static var needsSignIn: Bool { current != .local && !AccountModel.shared.isSignedIn }

    static let signInNotice = "登录后用 AI · 每月有免费额度"

    static var sessionToken: String? {
        Keychain.read(account: AccountModel.sessionKey).flatMap { $0.isEmpty ? nil : $0 }
    }

    @MainActor static var unavailableReason: String? {
        switch current {
        case .cloud: AccountModel.shared.isSignedIn ? nil : signInNotice
        case .local: AgentSettings.load().isConfigured ? nil : "未配置本地 AI，点这里设置"
        case .lobehub: LobeHubAccount.shared.isSignedIn ? nil : "登录 LobeHub 后使用 AI 助手"
        }
    }

    @MainActor static func settingsController() -> UIViewController {
        #if DEBUG
        if current == .local { return LocalAISettingsViewController() }
        #endif
        return AgentSettingsViewController()
    }

    static func cloudContext() -> CloudTurnContext {
        let env = HarnessEnvironment(actorId: AppServices.store.actorId.description, locale: .reply)
        return CloudTurnContext(locale: env.locale, timeZone: env.timeZone, actorId: AppServices.store.actorId,
                                displayName: try? AppServices.store.profile()?.displayName)
    }
}

extension UIAlertController {
    @MainActor func addLocalAISettings(from controller: UIViewController) {
        guard AISource.current == .local, AISource.unavailableReason != nil else { return }
        addAction(UIAlertAction(title: "去设置", style: .default) { [weak controller] _ in
            controller?.navigationController?.pushViewController(AISource.settingsController(), animated: true)
        })
    }
}

extension AppServices {
    static let agentSocket = AgentSocket {
        guard let token = AISource.sessionToken else { throw AgentSocketError.closed(4401) }
        return URLSessionAgentConnection(request: relay.agentSocketRequest(sessionToken: token))
    }
}

extension Locale {
    // The UI ships only in Simplified Chinese, so a phone set to English must not switch the agent's reply language.
    static var reply: Locale { Locale(languageCode: .chinese, script: .hanSimplified, languageRegion: Locale.current.region) }
}
